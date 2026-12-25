const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const x86_avx2 = @import("x86_avx2.zig");

const has_avx = builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);

const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Words4 = @Vector(4, u64);
const Ints8 = @Vector(8, i32);
const SignedWords16 = @Vector(16, i16);
const byte_pack_pattern = [16]u8{ 0, 11, 6, 1, 12, 7, 2, 13, 8, 3, 14, 9, 4, 15, 10, 5 };
const word_pack_pattern = [16]u8{ 0, 1, 6, 7, 12, 13, 2, 3, 8, 9, 14, 15, 4, 5, 10, 11 };

inline fn rotateLanes(value: anytype, comptime count: usize) @TypeOf(value) {
    const V = @TypeOf(value);
    const len = @typeInfo(V).vector.len;
    const mask: @Vector(len, i32) = comptime blk: {
        var indices: [len]i32 = undefined;
        for (&indices, 0..) |*index, i| {
            index.* = @intCast(i / 16 * 16 + (i + count) % 16);
        }
        break :blk indices;
    };
    return @shuffle(u8, value, undefined, mask);
}

inline fn mixLanes(first: anytype, middle: @TypeOf(first), last: @TypeOf(first)) @TypeOf(first) {
    // Explicit word/byte blends keep LLVM from splitting a shared input load into
    // scalar byte/word inserts inside streaming loops.
    return blendLastFive(blendWords(first, middle, 0xf8), last);
}

inline fn mixWordLanes(first: anytype, middle: @TypeOf(first), last: @TypeOf(first)) @TypeOf(first) {
    const V = @TypeOf(first);
    // The immediate selects words 3 through 5 in each half. Naming (V)PBLENDW
    // keeps LLVM from splitting a shared input load into scalar broadcasts.
    const first_and_middle = blendWords(first, middle, 0x38);
    // Doublewords 3 and 7 supply the last two words in each half.
    if (V == Bytes32) {
        return asm ("vpblendd $0x88, %[last], %[first_and_middle], %[result]"
            : [result] "=x" (-> Bytes32),
            : [last] "x" (last),
              [first_and_middle] "x" (first_and_middle),
        );
    }
    return blendWords(first_and_middle, last, 0xc0);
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
    const mid = asm ("vpblendd $0xf0, %[a], %[c], %[r]"
        : [r] "=x" (-> Bytes32),
        : [c] "x" (c),
          [a] "x" (a),
    );
    return .{
        x86_avx2.combineLo128(Bytes32, a, b),
        mid,
        x86_avx2.combineHi128(Bytes32, b, c),
    };
}

inline fn pack3x32Slices(values: [3]Bytes32) [3]Bytes32 {
    const mask: Bytes32 = byte_pack_pattern ++ byte_pack_pattern;
    const r = values[0];
    const g = rotateLanes(values[1], 5);
    const b = rotateLanes(values[2], 10);
    return .{
        avx2.shuffleBytes(mixLanes(r, b, g), mask),
        avx2.shuffleBytes(mixLanes(g, r, b), mask),
        avx2.shuffleBytes(mixLanes(b, g, r), mask),
    };
}

inline fn pack3x16WordSlices(values: [3]Bytes32) [3]Bytes32 {
    const mask: Bytes32 = word_pack_pattern ++ word_pack_pattern;
    const r = values[0];
    const g = rotateLanes(values[1], 5 * @sizeOf(u16));
    const b = rotateLanes(values[2], 2 * @sizeOf(u16));
    return .{
        avx2.shuffleBytes(mixWordLanes(r, g, b), mask),
        avx2.shuffleBytes(mixWordLanes(b, r, g), mask),
        avx2.shuffleBytes(mixWordLanes(g, b, r), mask),
    };
}

/// Packs three byte planes into 16 consecutive RGB triples (128-bit SSSE3+SSE4.1/AVX).
pub inline fn pack3x16(values: [3]Bytes16) [3]Bytes16 {
    const mask: Bytes16 = byte_pack_pattern;
    const r = values[0];
    const g = rotateLanes(values[1], 5);
    const b = rotateLanes(values[2], 10);
    return .{
        shuffleBytesAny(mixLanes(r, b, g), mask),
        shuffleBytesAny(mixLanes(g, r, b), mask),
        shuffleBytesAny(mixLanes(b, g, r), mask),
    };
}

/// Packs three byte planes into 32 consecutive RGB triples using LLVM's AVX2 backend.
pub inline fn pack3x32(values: [3]Bytes32) [3]Bytes32 {
    const a_slices, const b_slices, const c_slices = pack3x32Slices(values);
    return joinRgbSlices(a_slices, b_slices, c_slices);
}

/// Stores three byte planes into 96 contiguous bytes in increasing address order.
pub inline fn store3x32(dst: [*]u8, values: [3]Bytes32) void {
    const rows = pack3x32(values);
    @as(*align(1) Bytes32, @ptrCast(dst + 0)).* = rows[0];
    @as(*align(1) Bytes32, @ptrCast(dst + 32)).* = rows[1];
    @as(*align(1) Bytes32, @ptrCast(dst + 64)).* = rows[2];
}

/// Packs three 16-bit planes into 8 consecutive RGB triples (128-bit SSSE3+SSE4.1/AVX).
pub inline fn pack3x8Words(values: [3]Bytes16) [3]Bytes16 {
    const mask: Bytes16 = word_pack_pattern;
    const r = values[0];
    const g = rotateLanes(values[1], 5 * @sizeOf(u16));
    const b = rotateLanes(values[2], 2 * @sizeOf(u16));
    return .{
        shuffleBytesAny(mixWordLanes(r, g, b), mask),
        shuffleBytesAny(mixWordLanes(b, r, g), mask),
        shuffleBytesAny(mixWordLanes(g, b, r), mask),
    };
}

/// Packs three 16-bit planes into 16 consecutive RGB triples.
pub inline fn pack3x16Words(values: [3]Bytes32) [3]Bytes32 {
    const a_slices, const b_slices, const c_slices = pack3x16WordSlices(values);
    return joinRgbSlices(a_slices, b_slices, c_slices);
}

/// Stores three 16-bit planes into 96 contiguous bytes in increasing address order.
pub inline fn store3x16Words(dst: [*]u8, values: [3]Bytes32) void {
    const rows = pack3x16Words(values);
    @as(*align(1) Bytes32, @ptrCast(dst + 0)).* = rows[0];
    @as(*align(1) Bytes32, @ptrCast(dst + 32)).* = rows[1];
    @as(*align(1) Bytes32, @ptrCast(dst + 64)).* = rows[2];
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

inline fn shuffleBytesAny(value: anytype, indices: @TypeOf(value)) @TypeOf(value) {
    const V = @TypeOf(value);
    if (V == Bytes32) return avx2.shuffleBytes(value, indices);
    if (comptime has_avx) {
        return asm ("vpshufb %[indices], %[value], %[result]"
            : [result] "=x" (-> Bytes16),
            : [value] "x" (value),
              [indices] "x" (indices),
        );
    }
    var result = value;
    asm ("pshufb %[indices], %[result]"
        : [result] "+x" (result),
        : [indices] "x" (indices),
    );
    return result;
}

inline fn alignLanes(low: anytype, high: @TypeOf(low), comptime count: u8) @TypeOf(low) {
    const V = @TypeOf(low);
    // Preserve the shared inverse shuffles instead of folding this into
    // separate byte shuffles for each output.
    if (comptime (V == Bytes32 or has_avx)) {
        return asm ("vpalignr %[count], %[low], %[high], %[result]"
            : [result] "=x" (-> V),
            : [low] "x" (low),
              [high] "x" (high),
              [count] "i" (count),
        );
    }
    var result = high;
    asm ("palignr %[count], %[low], %[result]"
        : [result] "+x" (result),
        : [low] "x" (low),
          [count] "i" (count),
    );
    return result;
}

inline fn blendWords(first: anytype, second: @TypeOf(first), comptime control: u8) @TypeOf(first) {
    const V = @TypeOf(first);
    if (comptime (V == Bytes32 or has_avx)) {
        return asm ("vpblendw %[control], %[second], %[first], %[result]"
            : [result] "=x" (-> V),
            : [first] "x" (first),
              [second] "x" (second),
              [control] "i" (control),
        );
    }
    var result = first;
    asm ("pblendw %[control], %[second], %[result]"
        : [result] "+x" (result),
        : [second] "x" (second),
          [control] "i" (control),
    );
    return result;
}

inline fn blendLastFive(first: anytype, second: @TypeOf(first)) @TypeOf(first) {
    const V = @TypeOf(first);
    if (comptime V == Bytes32) {
        // 3x single-uop bitwise ops beat 4-uop vpblendvb by 23-35% on Gracemont & Golden Cove.
        const mask: Bytes32 = comptime blk: {
            var bytes: [32]u8 = undefined;
            for (&bytes, 0..) |*value, i| value.* = if (i % 16 >= 11) 0xff else 0;
            break :blk bytes;
        };
        const keep = asm ("vpandn %[first], %[mask], %[result]"
            : [result] "=x" (-> Bytes32),
            : [mask] "x" (mask),
              [first] "x" (first),
        );
        const take = asm ("vpand %[second], %[mask], %[result]"
            : [result] "=x" (-> Bytes32),
            : [mask] "x" (mask),
              [second] "x" (second),
        );
        return asm ("vpor %[take], %[keep], %[result]"
            : [result] "=x" (-> Bytes32),
            : [keep] "x" (keep),
              [take] "x" (take),
        );
    }
    const mask: V = comptime blk: {
        var bytes: [@typeInfo(V).vector.len]u8 = undefined;
        for (&bytes, 0..) |*value, i| value.* = if (i % 16 >= 11) 0x80 else 0;
        break :blk bytes;
    };
    if (comptime has_avx) {
        return asm ("vpblendvb %[mask], %[second], %[first], %[result]"
            : [result] "=x" (-> V),
            : [first] "x" (first),
              [second] "x" (second),
              [mask] "x" (mask),
        );
    }
    var result = first;
    asm ("pblendvb %[mask], %[second], %[result]"
        : [result] "+x" (result),
        : [second] "x" (second),
          [mask] "{xmm0}" (mask),
    );
    return result;
}

inline fn unpackByteSlices(a: anytype, b: @TypeOf(a), c: @TypeOf(a)) [3]@TypeOf(a) {
    // Red is already at its final positions. The other planes wrap at lane edges.
    return .{
        blendLastFive(blendWords(a, b, 0xf8), c),
        alignLanes(a, blendWords(b, c, 0xf8), 11),
        alignLanes(blendLastFive(a, b), c, 6),
    };
}

inline fn unpackWordSlices(a: anytype, b: @TypeOf(a), c: @TypeOf(a)) [3]@TypeOf(a) {
    // Words six and seven of each lane form the final doubleword.
    const green_start = if (@TypeOf(a) == Bytes32)
        asm ("vpblendd $0x88, %[b], %[a], %[result]"
            : [result] "=x" (-> Bytes32),
            : [a] "x" (a),
              [b] "x" (b),
        )
    else
        blendWords(a, b, 0xc0);
    return .{
        mixWordLanes(a, b, c),
        alignLanes(green_start, c, 6),
        alignLanes(a, blendWords(b, c, 0x38), 12),
    };
}

/// Separates 16 packed RGB byte triples into three planes.
pub inline fn unpack3x16(rows: [3]Bytes16) [3]Bytes16 {
    const mask: Bytes16 = comptime inverseMask(byte_pack_pattern);
    return unpackByteSlices(
        shuffleBytesAny(rows[0], mask),
        shuffleBytesAny(rows[1], mask),
        shuffleBytesAny(rows[2], mask),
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

/// Loads 96 bytes (32 RGB byte triples) directly into three planes without vperm2i128.
pub inline fn load3x32(src: [*]const u8) [3]Bytes32 {
    const mask = comptime inverseMask(byte_pack_pattern);
    const x = x86_avx2.loadPair128(Bytes32, src, 0, 48);
    const y = x86_avx2.loadPair128(Bytes32, src, 16, 64);
    const z = x86_avx2.loadPair128Last(Bytes32, src, 32, 80);
    return unpackByteSlices(
        avx2.shuffleBytes(x, mask ++ mask),
        avx2.shuffleBytes(y, mask ++ mask),
        avx2.shuffleBytes(z, mask ++ mask),
    );
}

/// Separates 8 packed RGB word triples into three planes (128-bit SSSE3+SSE4.1/AVX).
pub inline fn unpack3x8Words(rows: [3]Bytes16) [3]Bytes16 {
    const mask: Bytes16 = comptime inverseMask(word_pack_pattern);
    return unpackWordSlices(
        shuffleBytesAny(rows[0], mask),
        shuffleBytesAny(rows[1], mask),
        shuffleBytesAny(rows[2], mask),
    );
}

/// Separates 16 packed RGB word triples into three planes.
pub inline fn unpack3x16Words(rows: [3]Bytes32) [3]Bytes32 {
    const x, const y, const z = splitRgbSlices(rows);
    const mask = comptime inverseMask(word_pack_pattern);
    return unpackWordSlices(
        avx2.shuffleBytes(x, mask ++ mask),
        avx2.shuffleBytes(y, mask ++ mask),
        avx2.shuffleBytes(z, mask ++ mask),
    );
}

/// Loads 96 bytes (16 RGB 16-bit triples) directly into three planes without vperm2i128.
pub inline fn load3x16Words(src: [*]const u8) [3]Bytes32 {
    const mask = comptime inverseMask(word_pack_pattern);
    const x = x86_avx2.loadPair128(Bytes32, src, 0, 48);
    const y = x86_avx2.loadPair128(Bytes32, src, 16, 64);
    const z = x86_avx2.loadPair128Last(Bytes32, src, 32, 80);
    return unpackWordSlices(
        avx2.shuffleBytes(x, mask ++ mask),
        avx2.shuffleBytes(y, mask ++ mask),
        avx2.shuffleBytes(z, mask ++ mask),
    );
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
