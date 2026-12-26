const std = @import("std");
const builtin = @import("builtin");
const icuz = @import("icuz");
const build_options = @import("build_options");
const collation = icuz.collation;
const Allocator = std.mem.Allocator;

const Case = struct {
    name: []const u8,
    length: usize,
    motif: []const u8,
    options: collation.Options = .{},
};

const cases: []const Case = &.{
    .{ .name = "label", .length = 31, .motif = "Résumé 2 / café" },
    .{ .name = "stack-511", .length = 511, .motif = "Zürich 中文 12 é" },
    .{ .name = "stack-512", .length = 512, .motif = "Zürich 中文 12 é" },
    .{ .name = "heap-513", .length = 513, .motif = "Zürich 中文 12 é" },
    .{ .name = "ascii-8192", .length = 8192, .motif = "Section 12: SIMD and Unicode collation. " },
    .{ .name = "zh-8192", .length = 8192, .motif = "字体和文本排序，文件路径与数字。", .options = .{ .locale = "zh-Hans" } },
    .{ .name = "mixed-32768", .length = 32768, .motif = "Zürich 中文 12 é 𐐷 🙂 ", .options = .{ .numeric = true } },
};

fn fill(text: []u8, motif: []const u8) void {
    var offset: usize = 0;
    while (text.len - offset >= motif.len) : (offset += motif.len)
        @memcpy(text[offset..][0..motif.len], motif);
    @memset(text[offset..], 'x');
}

fn oracle(text: []const u8) usize {
    var result: usize = 0;
    for (text) |byte| result += @intFromBool(byte < 0x80 or byte >= 0xc0);
    return result;
}

fn observed() usize {
    if (build_options.observe_zev_count)
        return @import("zev_count").observed(.countCodepoints, .base);
    return 0;
}

fn verifyCalls(before: usize, expected: usize) !void {
    if (build_options.observe_zev_count and observed() - before != expected)
        return error.WrongCountEntry;
}

fn verifyCount(text: []const u8) !void {
    const before = observed();
    if (icuz.scalar.countCodepoints(text) != oracle(text)) return error.WrongCount;
    try verifyCalls(before, 1);
}

fn verifyGuardPage() !usize {
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, 3 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const bytes = mapping[page..][0..page];
    const prot_rc = if (builtin.os.tag == .linux)
        std.os.linux.mprotect(bytes.ptr, page, .{ .READ = true, .WRITE = true })
    else
        std.c.mprotect(@ptrCast(@alignCast(bytes.ptr)), page, .{ .READ = true, .WRITE = true });
    if (prot_rc != 0) return error.ProtectFailed;
    for (0..3) |pattern| {
        for (bytes, 0..) |*byte, i| byte.* = switch (pattern) {
            0 => 0x80,
            1 => 0xff,
            else => @truncate(i * 73 + 11),
        };
        for (0..514) |len| try verifyCount(bytes[page - len ..]);
    }
    try verifyCount(mapping[0..0]);
    return 3 * 514 + 1;
}

fn verifyInvalid(allocator: Allocator, text: []const u8, key: *std.ArrayList(u32)) !void {
    try verifyCount(text);
    var before = observed();
    if (collation.sortKeyInto(allocator, text, .{}, key)) |_| {
        return error.InvalidInputAccepted;
    } else |err| if (err != error.InvalidUtf8) return err;
    try verifyCalls(before, @intFromBool(text.len > 512));
    before = observed();
    if (collation.collationElementsAlloc(allocator, text, .{})) |elements| {
        allocator.free(elements);
        return error.InvalidInputAccepted;
    } else |err| if (err != error.InvalidUtf8) return err;
    try verifyCalls(before, 1);
    key.clearRetainingCapacity();
}

fn verify(allocator: Allocator, writer: *std.Io.Writer, storage: []u8) !void {
    var bytes: [193]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @truncate(i * 37 + 13);
    for (0..64) |offset| for (0..130) |len| try verifyCount(bytes[offset..][0..len]);
    const guarded = try verifyGuardPage();

    var key: std.ArrayList(u32) = .empty;
    defer key.deinit(allocator);
    const invalid: []const []const u8 = &.{ "\x80", "\xc0\x80", "\xe0\x80\x80", "\xed\xa0\x80", "\xf4\x90\x80\x80", "\xf0\x90\x80", "\xff" };
    for (invalid) |suffix| {
        try verifyInvalid(allocator, suffix, &key);
        const long = storage[1..][0 .. 513 + suffix.len];
        @memset(long[0..513], 'a');
        @memcpy(long[513..], suffix);
        try verifyInvalid(allocator, long, &key);
    }
    var key_calls: usize = 0;
    var element_calls: usize = 0;
    for (cases) |case| for (0..16) |offset| {
        const text = storage[offset..][0..case.length];
        fill(text, case.motif);
        try verifyCount(text);
        // Exercise sortKeyInto with a reused, nonempty output buffer.
        try key.append(allocator, 0x12345678);
        var before = observed();
        try collation.sortKeyInto(allocator, text, case.options, &key);
        const key_uses_count: usize = @intFromBool(text.len > 512);
        try verifyCalls(before, key_uses_count);
        key_calls += key_uses_count;
        try writer.writeInt(u32, @intCast(key.items.len), .little);
        for (key.items) |weight| try writer.writeInt(u32, weight, .little);
        key.clearRetainingCapacity();
        before = observed();
        const elements = try collation.collationElementsAlloc(allocator, text, case.options);
        defer allocator.free(elements);
        try verifyCalls(before, 1);
        element_calls += 1;
        try writer.writeInt(u32, @intCast(elements.len), .little);
        for (elements) |element| {
            try writer.writeInt(u32, element.primary, .little);
            try writer.writeInt(u32, element.secondary, .little);
            try writer.writeInt(u32, element.tertiary, .little);
            try writer.writeByte(@intFromBool(element.variable));
        }
    };
    try writer.flush();
    std.debug.print("count_inputs={d} guard_inputs={d} invalid_inputs={d} valid_inputs={d} sort_count_calls={d} element_count_calls={d} observed={d}\n", .{
        64 * 130 + guarded + invalid.len * 2 + cases.len * 16,
        guarded,
        invalid.len * 2,
        cases.len * 16,
        key_calls,
        element_calls,
        observed(),
    });
}

const Operation = enum { count, sort_key, elements };

fn now() !u64 {
    if (builtin.os.tag == .linux) {
        var time: std.os.linux.timespec = undefined;
        if (std.os.linux.clock_gettime(.MONOTONIC, &time) != 0) return error.ClockFailed;
        return @as(u64, @intCast(time.sec)) * std.time.ns_per_s + @as(u64, @intCast(time.nsec));
    }
    var time: std.c.timespec = undefined;
    if (std.c.clock_gettime(.MONOTONIC, &time) != 0) return error.ClockFailed;
    return @as(u64, @intCast(time.sec)) * std.time.ns_per_s + @as(u64, @intCast(time.nsec));
}

fn runSample(comptime op: Operation, allocator: Allocator, text: []const u8, options: collation.Options, key: *std.ArrayList(u32), iterations: usize) !usize {
    var total: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(text.ptr);
        const value = switch (op) {
            .count => icuz.scalar.countCodepoints(text),
            .sort_key => blk: {
                try collation.sortKeyInto(allocator, text, options, key);
                std.mem.doNotOptimizeAway(key.items.ptr);
                break :blk key.items.len;
            },
            .elements => blk: {
                const elements = try collation.collationElementsAlloc(allocator, text, options);
                defer allocator.free(elements);
                std.mem.doNotOptimizeAway(elements.ptr);
                break :blk elements.len;
            },
        };
        total += value;
    }
    return total;
}

fn measure(allocator: Allocator, writer: *std.Io.Writer, storage: []u8) !void {
    var key: std.ArrayList(u32) = .empty;
    defer key.deinit(allocator);
    for (cases) |case| {
        const text = storage[1..][0..case.length];
        fill(text, case.motif);
        inline for (comptime std.meta.tags(Operation)) |op| {
            const iterations = switch (op) {
                .count => (16 << 20) / @max(text.len, 64),
                .sort_key, .elements => @max(8, (192 << 10) / @max(text.len, 128)),
            };
            const expected = try runSample(op, allocator, text, case.options, &key, 1);
            const start = try now();
            const result = try runSample(op, allocator, text, case.options, &key, iterations);
            const elapsed = try now() - start;
            if (result != expected * iterations) return error.InconsistentSample;
            try std.json.Stringify.value(.{
                .case = case.name,
                .op = @tagName(op),
                .length = text.len,
                .iterations = iterations,
                .result = result,
                .ns = elapsed,
            }, .{}, writer);
            try writer.writeByte('\n');
        }
    }
    try writer.flush();
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.ExpectedVerifyOrMeasure;
    const allocator = std.heap.smp_allocator;
    const storage = try allocator.alloc(u8, 32768 + 16);
    defer allocator.free(storage);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer = &stdout.interface;
    if (std.mem.eql(u8, args[1], "verify")) return verify(allocator, writer, storage);
    if (std.mem.eql(u8, args[1], "measure")) return measure(allocator, writer, storage);
    return error.ExpectedVerifyOrMeasure;
}
