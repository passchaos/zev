//! Exhaustive differential coverage for the target-neutral compact/expand
//! network, which is the last backend reached for every (element, lanes) pair
//! the table-driven SSSE3/AVX2 backends do not cover.
const std = @import("std");
const builtin = @import("builtin");
const Block = @import("../block.zig").Block;
const network = @import("compact_network_x86.zig");

const types = [_]type{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 };
const lanes = [_]usize{ 1, 2, 4, 8, 16, 32, 64 };
const sentinel: u64 = 0xa55a_5a5a_a55a_5a5a;

fn lanes_of(comptime N: usize) type {
    return @Int(.unsigned, N);
}

fn Word(comptime T: type) type {
    return std.meta.Int(.unsigned, @bitSizeOf(T));
}

/// Distinct patterns that stress sign bits, zero, all-ones, and typed payloads.
fn corpus(comptime T: type, comptime N: usize, selector: usize) [N]Word(T) {
    var words: [N]Word(T) = undefined;
    for (&words, 0..) |*word, lane| {
        const mixed = 0x9e37_79b9_7f4a_7c15 *% (@as(u64, lane) +% 0x1234_5678_9abc_def0 *% @as(u64, selector) +% 1);
        const wide: u64 = switch (lane % 4) {
            0 => 0,
            1 => std.math.maxInt(Word(T)),
            2 => mixed,
            else => mixed ^ 0x8000_0000_0000_0001,
        };
        word.* = @truncate(wide);
    }
    return words;
}

fn fillBits(comptime T: type) Word(T) {
    return @truncate(0x7fc0_0001_dead_beef);
}

fn checkBlock(comptime T: type, comptime N: usize, masks: []const lanes_of(N)) !void {
    if (comptime !network.supported(T, N)) return;
    const D = Block(T, .{ .fixed = N });
    const Bits = lanes_of(N);
    const U = Word(T);
    for ([_]usize{ 0, 1 }) |selector| {
        const words = corpus(T, N, selector);
        const value: D.V = @bitCast(words);
        for (masks) |bits| {
            errdefer std.debug.print("FAIL {s} x{d} bits={x} sel={d}\n", .{ @typeName(T), N, bits, selector });
            const mask = D.Mask.fromBits(bits);
            const count: usize = @popCount(bits);

            var expected: [N]U = @splat(0);
            var read: usize = 0;
            for (0..N) |lane| {
                if (bits & (@as(Bits, 1) << @intCast(lane)) == 0) continue;
                expected[read] = words[lane];
                read += 1;
            }

            try std.testing.expectEqual(count, read);
            try std.testing.expectEqual(expected, @as([N]U, @bitCast(D.compress(mask, value))));
            try std.testing.expectEqual(expected, @as([N]U, @bitCast(network.compress(T, N, value, bits))));

            // Exact-prefix store at a capacity of exactly `count`, then a roomy one.
            for ([_]usize{ count, count + N }) |capacity| {
                var output: [2 * N + 1]U = @splat(@truncate(sentinel));
                const actual = D.compressStore(@as([*]T, @ptrCast(&output))[0..capacity], mask, value);
                try std.testing.expectEqual(count, actual);
                try std.testing.expectEqualSlices(U, expected[0..count], output[0..count]);
                for (output[count..]) |word| try std.testing.expectEqual(@as(U, @truncate(sentinel)), word);
            }

            // Expansion: lane r receives the r-th packed value, other lanes the fill.
            const fill: T = @bitCast(fillBits(T));
            const compacted: [N]U = @bitCast(D.compress(mask, value));
            var expanded: [N]U = @splat(fillBits(T));
            read = 0;
            for (0..N) |lane| {
                if (bits & (@as(Bits, 1) << @intCast(lane)) == 0) continue;
                expanded[lane] = compacted[read];
                read += 1;
            }
            try std.testing.expectEqual(expanded, @as([N]U, @bitCast(D.expand(mask, @bitCast(compacted), fill))));

            // expandLoad consumes exactly `count` elements, then a roomy slice.
            for ([_]usize{ count, count + N }) |available| {
                var source: [2 * N]U = @splat(@truncate(0x0123_4567_89ab_cdef));
                for (source[0..available], 0..) |*slot, lane| slot.* = words[lane % N] ^ @as(U, @truncate(lane));
                var expect_load: [N]U = @splat(fillBits(T));
                for (0..N) |lane| {
                    if (bits & (@as(Bits, 1) << @intCast(lane)) == 0) continue;
                    const index: usize = @popCount(bits & ((@as(Bits, 1) << @intCast(lane)) -% 1));
                    expect_load[lane] = source[index];
                }
                const loaded = D.expandLoad(@as([*]T, @ptrCast(&source))[0..available], mask, fill);
                try std.testing.expectEqual(expect_load, @as([N]U, @bitCast(loaded)));
            }
        }
    }
}

fn TestCase(comptime T: type, comptime N: usize) type {
    return struct {
        bits: lanes_of(N) = 0,
        words: [N]Word(T) = @splat(0),
        const self = @This();
        const bytes = @sizeOf(T) * N;
        comptime {
            _ = self;
        }
    };
}

fn masksFor(comptime N: usize, storage: *[65536 + 4096]lanes_of(N)) []const lanes_of(N) {
    const Bits = lanes_of(N);
    if (N <= 16) {
        for (0..(@as(usize, 1) << N)) |bits| storage[bits] = @intCast(bits);
        return storage[0 .. @as(usize, 1) << @intCast(N)];
    }
    var count: usize = 0;
    const highest: Bits = @as(Bits, 1) << (N - 1);
    for ([_]Bits{ 0, 1, 2, 3, highest, highest | 1, ~@as(Bits, 0), ~@as(Bits, 0) - 1, @truncate(0x5555_5555_5555_5555), @truncate(0xaaaa_aaaa_aaaa_aaaa) }) |bits| {
        storage[count] = bits;
        count += 1;
    }
    var state: u64 = 0x243f_6a88_85a3_08d3;
    for (0..4096) |_| {
        state = state *% 6364136223846793005 +% 1442695040888963407;
        storage[count] = @truncate(state ^ (state >> 29));
        count += 1;
    }
    return storage[0..count];
}

test "compact network matches the scalar contract for every element and lane count" {
    if (comptime builtin.cpu.arch != .x86_64 or builtin.zig_backend != .stage2_llvm) return error.SkipZigTest;
    inline for (types) |T| {
        inline for (lanes) |N| {
            if (comptime network.supported(T, N)) {
                var storage: [65536 + 4096]lanes_of(N) = undefined;
                try checkBlock(T, N, masksFor(N, &storage));
            }
        }
    }
}

test "compact network single-lane shapes preserve the empty and full contract" {
    if (comptime builtin.cpu.arch != .x86_64 or builtin.zig_backend != .stage2_llvm) return error.SkipZigTest;
    inline for (types) |T| {
        const U = Word(T);
        const D = Block(T, .{ .fixed = 1 });
        const value: D.V = @bitCast(@as([1]U, .{@truncate(0xfff0_0000_0000_0001)}));
        try std.testing.expectEqual(@as([1]U, .{0}), @as([1]U, @bitCast(D.compress(D.Mask.fromBits(0), value))));
        try std.testing.expectEqual(@as([1]U, .{@truncate(0xfff0_0000_0000_0001)}), @as([1]U, @bitCast(D.compress(D.Mask.fromBits(1), value))));
        var dst: [1]U = .{@truncate(0x1111_2222_3333_4444)};
        try std.testing.expectEqual(@as(usize, 0), D.compressStore(@as([*]T, @ptrCast(&dst))[0..0], D.Mask.fromBits(0), value));
        try std.testing.expectEqual(@as([1]U, .{@truncate(0x1111_2222_3333_4444)}), dst);
        const fill: T = @bitCast(fillBits(T));
        try std.testing.expectEqual(@as([1]U, .{fillBits(T)}), @as([1]U, @bitCast(D.expandLoad(@as([*]T, @ptrCast(&dst))[0..0], D.Mask.fromBits(0), fill))));
        try std.testing.expectEqual(@as([1]U, .{@truncate(0x1111_2222_3333_4444)}), @as([1]U, @bitCast(D.expandLoad(@as([*]T, @ptrCast(&dst))[0..1], D.Mask.fromBits(1), fill))));
    }
}
