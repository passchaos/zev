const avx2 = @import("../intrinsics/x86_avx2.zig");

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Words16 = @Vector(16, u16);
const Words4 = @Vector(4, u64);
const Ints8 = @Vector(8, i32);
const SignedWords16 = @Vector(16, i16);
const byte_pack_pattern = [16]u8{ 0, 11, 6, 1, 12, 7, 2, 13, 8, 3, 14, 9, 4, 15, 10, 5 };
const word_pack_pattern = [16]u8{ 0, 1, 6, 7, 12, 13, 2, 3, 8, 9, 14, 15, 4, 5, 10, 11 };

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

inline fn mixWordLanes(first: Words16, middle: Words16, last: Words16) Bytes32 {
    // The immediate selects words 3 through 5 in each half. Naming VPBLENDW
    // keeps LLVM from splitting a shared input load into scalar broadcasts.
    const first_and_middle = asm ("vpblendw $0x38, %[middle], %[first], %[result]"
        : [result] "=x" (-> Words16),
        : [middle] "x" (middle),
          [first] "x" (first),
    );
    // Doublewords 3 and 7 supply the last two words in each half.
    return @bitCast(asm ("vpblendd $0x88, %[last], %[first_and_middle], %[result]"
        : [result] "=x" (-> Words16),
        : [last] "x" (last),
          [first_and_middle] "x" (first_and_middle),
    ));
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

inline fn joinRgbSlices(a: Bytes32, b: Bytes32, c: Bytes32) [3]Bytes32 {
    // Emit the three low-half fragments before the three high-half fragments.
    return .{
        joinLanes(a, b, 0, 0),
        joinLanes(c, a, 0, 1),
        joinLanes(b, c, 1, 1),
    };
}

/// Packs three byte planes into 32 consecutive RGB triples using LLVM's AVX2 backend.
pub inline fn pack3x32(values: [3]Bytes32) [3]Bytes32 {
    const mask: Bytes32 = byte_pack_pattern ++ byte_pack_pattern;

    const r = values[0];
    const g = rotateLanes(values[1], 5);
    const b = rotateLanes(values[2], 10);
    const a_slices = avx2.shuffleBytes(mixLanes(r, b, g), mask);
    const b_slices = avx2.shuffleBytes(mixLanes(g, r, b), mask);
    const c_slices = avx2.shuffleBytes(mixLanes(b, g, r), mask);

    return joinRgbSlices(a_slices, b_slices, c_slices);
}

/// Packs three 16-bit planes into 16 consecutive RGB triples.
pub inline fn pack3x16Words(values: [3]Bytes32) [3]Bytes32 {
    // Interleave the three word ranges within each half, keeping word bytes together.
    const mask: Bytes32 = word_pack_pattern ++ word_pack_pattern;

    const r: Words16 = @bitCast(values[0]);
    const g: Words16 = @bitCast(rotateLanes(values[1], 5 * @sizeOf(u16)));
    const b: Words16 = @bitCast(rotateLanes(values[2], 2 * @sizeOf(u16)));
    const a_slices = avx2.shuffleBytes(mixWordLanes(r, g, b), mask);
    const b_slices = avx2.shuffleBytes(mixWordLanes(b, r, g), mask);
    const c_slices = avx2.shuffleBytes(mixWordLanes(g, b, r), mask);

    return joinRgbSlices(a_slices, b_slices, c_slices);
}

inline fn splitRgbSlices(rows: [3]Bytes32) [3]Bytes32 {
    // Three contiguous loads are laid out as [a0,b0], [c0,a1], [b1,c1].
    return .{
        joinLanes(rows[0], rows[1], 0, 1),
        joinLanes(rows[0], rows[2], 1, 0),
        joinLanes(rows[1], rows[2], 0, 1),
    };
}

fn inverseMask(comptime pack_pattern: [16]u8) [16]u8 {
    const inverse = comptime blk: {
        var mask: [16]u8 = undefined;
        for (pack_pattern, 0..) |index, lane| mask[index] = @intCast(lane);
        break :blk mask;
    };
    return inverse;
}

inline fn alignLanes(low: anytype, high: @TypeOf(low), comptime count: u8) @TypeOf(low) {
    // Preserve the shared inverse shuffles instead of folding this into
    // separate byte shuffles for each output.
    return asm ("vpalignr %[count], %[low], %[high], %[result]"
        : [result] "=x" (-> @TypeOf(low)),
        : [low] "x" (low),
          [high] "x" (high),
          [count] "i" (count),
    );
}

inline fn blendWords(first: anytype, second: @TypeOf(first), comptime control: u8) @TypeOf(first) {
    return asm ("vpblendw %[control], %[second], %[first], %[result]"
        : [result] "=x" (-> @TypeOf(first)),
        : [first] "x" (first),
          [second] "x" (second),
          [control] "i" (control),
    );
}

inline fn blendLastFive(first: anytype, second: @TypeOf(first)) @TypeOf(first) {
    const V = @TypeOf(first);
    const mask: V = comptime blk: {
        var bytes: [@typeInfo(V).vector.len]u8 = undefined;
        for (&bytes, 0..) |*value, i| value.* = if (i % 16 >= 11) 0x80 else 0;
        break :blk bytes;
    };
    return asm ("vpblendvb %[mask], %[second], %[first], %[result]"
        : [result] "=x" (-> V),
        : [first] "x" (first),
          [second] "x" (second),
          [mask] "x" (mask),
    );
}

inline fn unpackByteSlices(a: anytype, b: @TypeOf(a), c: @TypeOf(a)) [3]@TypeOf(a) {
    // Red is already at its final positions. The other planes wrap at lane edges.
    return .{
        blendLastFive(blendWords(a, b, 0xf8), c),
        alignLanes(a, blendWords(b, c, 0xf8), 11),
        alignLanes(blendLastFive(a, b), c, 6),
    };
}

/// Separates 16 packed RGB byte triples into three planes.
pub inline fn unpack3x16(rows: [3]Bytes16) [3]Bytes16 {
    const mask = comptime inverseMask(byte_pack_pattern);
    return unpackByteSlices(
        avx2.shuffleBytes128(rows[0], mask),
        avx2.shuffleBytes128(rows[1], mask),
        avx2.shuffleBytes128(rows[2], mask),
    );
}

/// Separates 32 packed RGB byte triples into three planes.
pub inline fn unpack3x32(rows: [3]Bytes32) [3]Bytes32 {
    const x, const y, const z = splitRgbSlices(rows);
    const mask = comptime inverseMask(byte_pack_pattern);
    return unpackByteSlices(
        avx2.shuffleBytes(x, mask ++ mask),
        avx2.shuffleBytes(y, mask ++ mask),
        avx2.shuffleBytes(z, mask ++ mask),
    );
}

/// Separates 16 packed RGB word triples into three planes.
pub inline fn unpack3x16Words(rows: [3]Bytes32) [3]Bytes32 {
    const x, const y, const z = splitRgbSlices(rows);
    const mask = comptime inverseMask(word_pack_pattern);
    const a = avx2.shuffleBytes(x, mask ++ mask);
    const b = avx2.shuffleBytes(y, mask ++ mask);
    const c = avx2.shuffleBytes(z, mask ++ mask);
    const Dwords8 = @Vector(8, u32);
    // Words six and seven of each lane form the final doubleword.
    const green_start: Bytes32 = @bitCast(@shuffle(
        u32,
        @as(Dwords8, @bitCast(a)),
        @as(Dwords8, @bitCast(b)),
        [8]i32{ 0, 1, 2, ~@as(i32, 3), 4, 5, 6, ~@as(i32, 7) },
    ));
    return .{
        mixWordLanes(@bitCast(a), @bitCast(b), @bitCast(c)),
        alignLanes(green_start, c, 6),
        alignLanes(a, blendWords(b, c, 0x38), 12),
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
