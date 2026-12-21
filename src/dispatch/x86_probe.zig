const std = @import("std");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");

const Leaf = struct { eax: u32, ebx: u32, ecx: u32, edx: u32 };

fn cpuid(leaf: u32) Leaf {
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("cpuid"
        : [_] "={eax}" (eax),
          [_] "={ebx}" (ebx),
          [_] "={ecx}" (ecx),
          [_] "={edx}" (edx),
        : [_] "{eax}" (leaf),
          [_] "{ecx}" (@as(u32, 0)),
    );
    return .{ .eax = eax, .ebx = ebx, .ecx = ecx, .edx = edx };
}

/// Kept out of line. Every caller first proves XSAVE, OSXSAVE and AVX bits.
noinline fn readXcr0() u64 {
    var low: u32 = undefined;
    var high: u32 = undefined;
    asm volatile ("xgetbv"
        : [_] "={eax}" (low),
          [_] "={edx}" (high),
        : [_] "{ecx}" (@as(u32, 0)),
    );
    return @as(u64, high) << 32 | low;
}

/// Owns the real CPUID check so the instruction exception has one auditable edge.
pub noinline fn readXcr0IfEnabled() u64 {
    if (cpuid(0).eax < 1) return 0;
    const flags = asm volatile ("movl $1, %%eax\n\txorl %%ecx, %%ecx\n\tcpuid"
        : [_] "={ecx}" (-> u32),
        :
        : .{ .eax = true, .ebx = true, .edx = true });
    if (flags & 0x1c000000 != 0x1c000000) return 0;
    return readXcr0();
}

pub fn probe(io: std.Io, host: *m.Evidence) void {
    const max = cpuid(0).eax;
    if (max < 1) return;
    const one = cpuid(1);
    const seven = if (max >= 7) cpuid(7) else Leaf{ .eax = 0, .ebx = 0, .ecx = 0, .edx = 0 };
    const extended = if (cpuid(0x80000000).eax >= 0x80000001) cpuid(0x80000001) else Leaf{ .eax = 0, .ebx = 0, .ecx = 0, .edx = 0 };
    for (rules.x86) |rule| {
        const leaf = switch (rule.leaf) {
            1 => one,
            7 => seven,
            else => extended,
        };
        const value = switch (rule.register) {
            .ecx => leaf.ecx,
            .edx => leaf.edx,
            .ebx => leaf.ebx,
        };
        const index = @intFromEnum(rule.feature);
        host.known.addFeature(index);
        if (value & (@as(u32, 1) << rule.bit) != 0) host.yes.addFeature(index);
    }
    host.xsave = if (one.ecx & (1 << 26) != 0 and one.ecx & (1 << 27) != 0) .yes else .no;
    host.avx = .no;
    host.avx512 = .no;
    if (host.xsave == .yes and one.ecx & (1 << 28) != 0) {
        const xcr0 = readXcr0IfEnabled();
        host.avx = if (xcr0 & 0x6 == 0x6) .yes else .no;
        host.avx512 = if (xcr0 & 0xe6 == 0xe6) .yes else .no;
    }
    // CPUID observes the current CPU. Intersect independently reported flags for
    // all online CPUs, without modifying anyone's affinity or thread state.
    const file = std.Io.Dir.cwd().openFile(io, "/proc/cpuinfo", .{}) catch return;
    defer file.close(io);
    var buffer: [16 * 1024]u8 = undefined;
    var reader = file.reader(io, &buffer);
    var common = host.yes;
    const cpu_count = intersectCpuFlags(&reader.interface, &common) catch return;
    if (cpu_count == 0) return;
    host.yes = common;
    host.scope = .process;
    host.source = .cpuid_cpuinfo;
}

/// Consume each newline, including empty lines, and intersect every CPU record.
pub fn intersectCpuFlags(reader: *std.Io.Reader, common: *m.Features) !usize {
    var cpu_count: usize = 0;
    while (try reader.takeDelimiter('\n')) |line| {
        if (!std.mem.startsWith(u8, line, "flags")) continue;
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.InvalidCpuInfo;
        var flags: m.Features = .empty;
        var tokens = std.mem.tokenizeAny(u8, line[colon + 1 ..], " \t\r");
        while (tokens.next()) |token| for (rules.x86) |rule| if (std.mem.eql(u8, token, rule.linux)) {
            flags.addFeature(@intFromEnum(rule.feature));
        };
        for (rules.x86) |rule| if (!flags.isEnabled(@intFromEnum(rule.feature))) {
            common.removeFeature(@intFromEnum(rule.feature));
        };
        cpu_count += 1;
    }
    return cpu_count;
}
