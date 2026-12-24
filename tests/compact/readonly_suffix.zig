const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const Entry = enum { bits, predicate };

// An unchanged sentinel cannot detect a write followed by restoration. Place the
// end of every selected prefix at a page boundary and make the remaining roomy
// capacity readable but not writable, including the entire mask-zero target.
test "compressStore never writes a roomy read-only dword or qword suffix" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    var calls: usize = 0;
    inline for (.{ u32, i32, f32, u64, i64, f64 }) |T| calls += try check(T);
    try std.testing.expectEqual(@as(usize, 9792), calls);
}

fn Runtime(comptime T: type) type {
    const D = z.Block(T, .{ .fixed = 32 / @sizeOf(T) });
    return struct {
        // Keep the public call dependent on real runtime inputs. The predicate
        // entry loads separate data instead of constructing a mask from bits.
        noinline fn run(comptime entry: Entry, dst: []T, src: []const T, predicate: []const T, bits: u64) usize {
            const mask = switch (entry) {
                .bits => D.Mask.fromBits(bits),
                .predicate => D.ne(D.load(predicate), D.splat(0)),
            };
            return D.compressStore(dst, mask, D.load(src));
        }
    };
}

fn check(comptime T: type) !usize {
    const U = std.meta.Int(.unsigned, @bitSizeOf(T));
    const n = 32 / @sizeOf(T);
    const sentinel: U = std.math.maxInt(U) / 255 * 0xa6;
    const payloads: [8]U = if (@sizeOf(T) == 4)
        .{ 0x8000_0000, 0x7fc1_2345, 0xffc0_0123, 0, 0xffff_ffff, 0x7f80_0000, 0xff80_0000, 0x7f80_0001 }
    else
        .{ 0x8000_0000_0000_0000, 0x7ff8_1234_5678_9abc, 0xfff8_00ab_cdef_0123, 0, 0xffff_ffff_ffff_ffff, 0x7ff0_0000_0000_0000, 0xfff0_0000_0000_0000, 0x7ff0_0000_0000_0001 };
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, 4 * page, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    const live = mapping[page..][0 .. 2 * page];
    try protect(live, true);
    const words: []U = @ptrCast(@alignCast(live));
    const boundary = page / @sizeOf(T);
    @memset(words, sentinel);
    try protect(live[page..], false);

    var src_storage: [n + 4]T align(32) = @splat(0);
    var predicate_storage: [n + 4]T align(32) = @splat(0);
    const src = src_storage[1..][0..n];
    const predicate = predicate_storage[3..][0..n];
    try std.testing.expect(@intFromPtr(src.ptr) % 32 != 0);
    try std.testing.expect(@intFromPtr(predicate.ptr) % 32 != 0);
    var calls: usize = 0;
    for (0..2) |bank| {
        for (src, 0..) |*value, lane| value.* = @bitCast(payloads[(lane + 4 * bank) % payloads.len]);
        const saved_src = src_storage;
        for (0..(@as(usize, 1) << n)) |low| {
            var expected: [n]U = @splat(0);
            var count: usize = 0;
            // Independent scalar selection: neither Mask.count nor a private
            // permutation helper supplies the oracle's count or output order.
            for (src, predicate, 0..) |value, *condition, lane| {
                const selected = low & (@as(usize, 1) << @intCast(lane)) != 0;
                condition.* = if (selected) 1 else 0;
                if (!selected) continue;
                expected[count] = @bitCast(value);
                count += 1;
            }
            const saved_predicate = predicate_storage;
            // Public fromBits must discard every bit above the block's lanes.
            var bits: u64 = @as(u64, @intCast(low)) | ~((@as(u64, 1) << n) - 1);
            std.mem.doNotOptimizeAway(&bits);
            std.mem.doNotOptimizeAway(&src_storage);
            std.mem.doNotOptimizeAway(&predicate_storage);
            inline for (.{ Entry.bits, Entry.predicate }) |entry| {
                for ([_]usize{ count, count + 1, n + 3 }) |capacity| {
                    errdefer std.debug.print("read-only compressStore {s}: bank={d} bits={x} entry={s} capacity={d}\n", .{
                        @typeName(T), bank, low, @tagName(entry), capacity,
                    });
                    @memset(words[0..boundary], sentinel);
                    const start = boundary - count;
                    const dst: []T = @ptrCast(words[start..][0..capacity]);
                    const written = Runtime(T).run(entry, dst, src, predicate, bits);
                    try std.testing.expectEqual(count, written);
                    try std.testing.expectEqualSlices(U, expected[0..count], words[start..boundary]);
                    try std.testing.expect(std.mem.allEqual(U, words[0..start], sentinel));
                    try std.testing.expect(std.mem.allEqual(U, words[boundary..], sentinel));
                    try std.testing.expectEqual(@as([n + 4]U, @bitCast(saved_src)), @as([n + 4]U, @bitCast(src_storage)));
                    try std.testing.expectEqual(@as([n + 4]U, @bitCast(saved_predicate)), @as([n + 4]U, @bitCast(predicate_storage)));
                    calls += 1;
                }
            }
        }
    }
    return calls;
}

fn protect(bytes: []u8, writable: bool) !void {
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(bytes.ptr)), bytes.len, .{ .READ = true, .WRITE = writable }));
}
