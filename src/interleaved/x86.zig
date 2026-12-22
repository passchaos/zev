const avx2 = @import("../intrinsics/x86_avx2.zig");

const Bytes32 = @Vector(32, u8);
const Words4 = @Vector(4, u64);
const Ints8 = @Vector(8, i32);
const SignedWords16 = @Vector(16, i16);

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
    const pattern = [16]u8{ 0, 11, 6, 1, 12, 7, 2, 13, 8, 3, 14, 9, 4, 15, 10, 5 };
    const mask: Bytes32 = pattern ++ pattern;

    const r = values[0];
    const g = rotateLanes(values[1], 5);
    const b = rotateLanes(values[2], 10);
    const a_slices = avx2.shuffleBytes(mixLanes(r, b, g), mask);
    const b_slices = avx2.shuffleBytes(mixLanes(g, r, b), mask);
    const c_slices = avx2.shuffleBytes(mixLanes(b, g, r), mask);

    // The lower lanes cover pixels 0–15 and the upper lanes cover pixels 16–31.
    return .{
        joinLanes(a_slices, b_slices, 0, 0),
        joinLanes(c_slices, a_slices, 0, 1),
        joinLanes(b_slices, c_slices, 1, 1),
    };
}

inline fn packSignedWords(a: Ints8, b: Ints8) SignedWords16 {
    return @extern(*const fn (Ints8, Ints8) callconv(.c) SignedWords16, .{
        .name = "llvm.x86.avx2.packssdw",
    })(a, b);
}

/// Saturates four i32 planes to bytes and interleaves eight frames.
pub inline fn pack4x8NarrowSat(values: [4]Ints8) Bytes32 {
    // Signed saturation keeps positive values above maxInt(i16) positive for PACKUSWB.
    const channels01 = packSignedWords(values[0], values[1]);
    const channels23 = packSignedWords(values[2], values[3]);
    const bytes = @extern(*const fn (SignedWords16, SignedWords16) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.packuswb",
    })(channels01, channels23);

    // Each lane contains four consecutive samples from each channel.
    const mask = [16]u8{ 0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15 };
    return avx2.shuffleBytes(bytes, mask ++ mask);
}

pub inline fn storeU24Le4(dst: *[12]u8, words: @Vector(4, u32)) void {
    const bytes: @Vector(16, u8) = @bitCast(words);
    // Keep the full XMM width so both stores can use the same shuffle result.
    const mask = [16]i32{ 0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, undefined, undefined, undefined, undefined };
    const packed_bytes = @shuffle(u8, bytes, undefined, mask);
    const qwords: @Vector(2, u64) = @bitCast(packed_bytes);
    const dwords: @Vector(4, u32) = @bitCast(packed_bytes);
    dst[0..8].* = @bitCast(qwords[0]);
    dst[8..12].* = @bitCast(dwords[2]);
}

pub inline fn storeU24Le8(dst: *[24]u8, words: @Vector(8, u32)) void {
    // The high lane ends with the four bytes needed to complete the 16-byte store.
    // Its first eight bytes form the remaining store.
    const mask: Bytes32 = .{
        0, 1, 2, 4, 5,  6,  8,  9,  10,   12,   13,   14,   0x80, 0x80, 0x80, 0x80,
        5, 6, 8, 9, 10, 12, 13, 14, 0x80, 0x80, 0x80, 0x80, 0,    1,    2,    4,
    };
    const fragments: [2]@Vector(4, u32) = @bitCast(avx2.shuffleBytes(@bitCast(words), mask));
    const first = @shuffle(u32, fragments[0], fragments[1], [4]i32{ 0, 1, 2, ~@as(i32, 3) });
    const last = @shuffle(u32, fragments[1], undefined, [2]i32{ 0, 1 });
    dst[0..16].* = @bitCast(first);
    dst[16..24].* = @bitCast(last);
}
