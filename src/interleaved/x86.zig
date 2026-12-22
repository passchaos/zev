const Bytes32 = @Vector(32, u8);
const Words4 = @Vector(4, u64);

inline fn rotateLanes(value: Bytes32, comptime count: usize) Bytes32 {
    const mask: @Vector(32, i32) = comptime blk: {
        var indices: [32]i32 = undefined;
        for (&indices, 0..) |*index, i| {
            index.* = @intCast(i / 16 * 16 + (i + count) % 16);
        }
        break :blk indices;
    };
    return @shuffle(u8, value, undefined, mask);
}

inline fn mixLanes(first: Bytes32, middle: Bytes32, last: Bytes32) Bytes32 {
    const first_six: @Vector(32, bool) = comptime blk: {
        var mask: [32]bool = undefined;
        for (&mask, 0..) |*bit, i| bit.* = i % 16 < 6;
        break :blk mask;
    };
    const last_five: @Vector(32, bool) = comptime blk: {
        var mask: [32]bool = undefined;
        for (&mask, 0..) |*bit, i| bit.* = i % 16 >= 11;
        break :blk mask;
    };
    const first_and_middle = @select(u8, first_six, first, middle);
    return @select(u8, last_five, last, first_and_middle);
}

inline fn joinLanes(first: Bytes32, last: Bytes32, comptime first_lane: i32, comptime last_lane: i32) Bytes32 {
    const first_word = first_lane * 2;
    const last_word = last_lane * 2;
    return @bitCast(@shuffle(
        u64,
        @as(Words4, @bitCast(first)),
        @as(Words4, @bitCast(last)),
        [4]i32{ first_word, first_word + 1, ~last_word, ~(last_word + 1) },
    ));
}

/// Packs three byte planes into 32 consecutive RGB triples using LLVM's AVX2 backend.
pub inline fn pack3x32(values: [3]Bytes32) [3]Bytes32 {
    const shuffle = @extern(*const fn (Bytes32, Bytes32) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.pshuf.b",
    });
    const pattern = [16]u8{ 0, 11, 6, 1, 12, 7, 2, 13, 8, 3, 14, 9, 4, 15, 10, 5 };
    const mask: Bytes32 = pattern ++ pattern;

    const r = values[0];
    const g = rotateLanes(values[1], 5);
    const b = rotateLanes(values[2], 10);
    const a_slices = shuffle(mixLanes(r, b, g), mask);
    const b_slices = shuffle(mixLanes(g, r, b), mask);
    const c_slices = shuffle(mixLanes(b, g, r), mask);

    // The lower lanes cover pixels 0–15 and the upper lanes cover pixels 16–31.
    return .{
        joinLanes(a_slices, b_slices, 0, 0),
        joinLanes(c_slices, a_slices, 0, 1),
        joinLanes(b_slices, c_slices, 1, 1),
    };
}
