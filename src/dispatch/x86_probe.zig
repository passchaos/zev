const std = @import("std");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");
const cpuinfo = @import("cpuinfo.zig");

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

// Linux can disable CPUID for the calling thread (ARCH_SET_CPUID). Query
// permission without executing CPUID; an unavailable query proves nothing.
fn cpuidEnabled() bool {
    return std.os.linux.syscall2(.arch_prctl, 0x1011, 0) == 1; // ARCH_GET_CPUID
}

/// Owns the real CPUID check so the instruction exception has one auditable edge.
pub noinline fn readXcr0IfEnabled() u64 {
    if (!cpuidEnabled()) return 0;
    if (cpuid(0).eax < 1) return 0;
    const flags = asm volatile ("movl $1, %%eax\n\txorl %%ecx, %%ecx\n\tcpuid"
        : [_] "={ecx}" (-> u32),
        :
        : .{ .eax = true, .ebx = true, .edx = true });
    if (flags & 0x1c000000 != 0x1c000000) return 0;
    return readXcr0();
}

pub fn probe(io: std.Io, host: *m.Evidence) void {
    // CPUID samples one CPU. Publish it only after intersecting a complete,
    // stable online topology. Affinity is allowed to change within that set.
    var before_buffer: [4096]u8 = undefined;
    const before = readOnline(io, &before_buffer) catch |err| {
        host.failure = .{ .stage = .online_before, .reason = onlineFailure(err) };
        return;
    };
    // Check after I/O, which can resume on a different native thread.
    if (!cpuidEnabled()) {
        host.failure = .{ .stage = .cpuid, .reason = .capability_unknown };
        return;
    }
    const max = cpuid(0).eax;
    if (max < 1) {
        host.failure = .{ .stage = .cpuid, .reason = .capability_unknown };
        return;
    }
    const one = cpuid(1);
    const seven = if (max >= 7) cpuid(7) else Leaf{ .eax = 0, .ebx = 0, .ecx = 0, .edx = 0 };
    const extended = if (cpuid(0x80000000).eax >= 0x80000001) cpuid(0x80000001) else Leaf{ .eax = 0, .ebx = 0, .ecx = 0, .edx = 0 };
    var observed = host.*;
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
        observed.known.addFeature(index);
        if (value & (@as(u32, 1) << rule.bit) != 0) observed.yes.addFeature(index);
    }
    observed.xsave = if (one.ecx & (1 << 26) != 0 and one.ecx & (1 << 27) != 0) .yes else .no;
    observed.avx = .no;
    observed.avx512 = .no;
    if (observed.xsave == .yes and one.ecx & (1 << 28) != 0) {
        const xcr0 = readXcr0IfEnabled();
        observed.avx = if (xcr0 & 0x6 == 0x6) .yes else .no;
        observed.avx512 = if (xcr0 & 0xe6 == 0xe6) .yes else .no;
    }
    const file = std.Io.Dir.cwd().openFile(io, "/proc/cpuinfo", .{}) catch {
        host.failure = .{ .stage = .cpuinfo, .reason = .open_failed };
        return;
    };
    defer file.close(io);
    var buffer: [16 * 1024]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const cpu_count = cpuinfo.intersectCpuFlags(&reader.interface, &observed.yes, before) catch |err| {
        host.failure = .{ .stage = .cpuinfo, .reason = switch (err) {
            error.ReadFailed => .read_failed,
            error.IncompleteCpuSnapshot, error.StreamTooLong => .incomplete_data,
            else => .invalid_data,
        } };
        return;
    };
    if (cpu_count == 0) {
        host.failure = .{ .stage = .cpuinfo, .reason = .incomplete_data };
        return;
    }
    var after_buffer: [4096]u8 = undefined;
    const after = readOnline(io, &after_buffer) catch |err| {
        host.failure = .{ .stage = .online_after, .reason = onlineFailure(err) };
        return;
    };
    if (!std.mem.eql(u8, before, after)) {
        host.failure = .{ .stage = .online_after, .reason = .scope_changed };
        return;
    }
    observed.scope = .process;
    observed.source = .cpuid_cpuinfo;
    host.* = observed;
}

fn readOnline(io: std.Io, buffer: []u8) error{ OpenFailed, ReadFailed, IncompleteInput }![]const u8 {
    const file = std.Io.Dir.cwd().openFile(io, "/sys/devices/system/cpu/online", .{}) catch return error.OpenFailed;
    defer file.close(io);
    var scratch: [128]u8 = undefined;
    var reader = file.reader(io, &scratch);
    const n = reader.interface.readSliceShort(buffer) catch return error.ReadFailed;
    if (n == buffer.len) return error.IncompleteInput;
    const result = std.mem.trim(u8, buffer[0..n], " \t\r\n");
    if (result.len == 0) return error.IncompleteInput;
    return result;
}

fn onlineFailure(err: error{ OpenFailed, ReadFailed, IncompleteInput }) @FieldType(m.ProbeFailure, "reason") {
    return switch (err) {
        error.OpenFailed => .open_failed,
        error.ReadFailed => .read_failed,
        error.IncompleteInput => .incomplete_data,
    };
}
