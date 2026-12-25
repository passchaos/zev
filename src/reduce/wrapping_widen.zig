const std = @import("std");
const blocks = @import("../block.zig");
const wrapping_bytes_x86 = @import("wrapping_bytes_x86.zig");
const x86 = @import("wrapping_widen_x86.zig");

/// Returns true iff every possible value of T fits Acc without conversion trap,
/// T is strictly narrower than Acc, and Acc is a standard 16/32/64-bit integer.
pub fn supported(comptime T: type, comptime Acc: type) bool {
    const ti = @typeInfo(T);
    const ai = @typeInfo(Acc);
    if (ti != .int or ai != .int) return false;
    const tb = ti.int.bits;
    const ab = ai.int.bits;
    if (tb >= ab) return false;
    if (ab != 16 and ab != 32 and ab != 64) return false;
    // Signed inputs cannot safely widen into unsigned accumulators (negatives trap).
    if (ti.int.signedness == .signed and ai.int.signedness == .unsigned) return false;
    return tb == 8 or tb == 16 or tb == 32;
}

inline fn finishModular(comptime Acc: type, total_u64: u64) Acc {
    const U = @Int(.unsigned, @bitSizeOf(Acc));
    return @bitCast(@as(U, @truncate(total_u64)));
}

// Modular widening sum: every T value is representable in Acc, so modular
// addition may be reassociated without losing a conversion trap.
pub inline fn sum(comptime T: type, comptime Acc: type, src: []const T) Acc {
    comptime {
        if (!supported(T, Acc)) @compileError("unsupported wrapping widening pair");
    }
    if (comptime x86.is_x86) {
        if (comptime T == u8 or T == i8) return wrapping_bytes_x86.sum(T, Acc, src);
        const U = @Int(.unsigned, @bitSizeOf(Acc));
        if (comptime T == u16 or T == i16) return @bitCast(@as(U, @truncate(x86.sum16U64(T, src))));
        if (comptime T == u32 or T == i32) return @bitCast(@as(U, @truncate(x86.sum32To64X86(T, src))));
    }
    if (comptime @bitSizeOf(T) == 16) return sum16Portable(T, Acc, src);
    if (comptime @bitSizeOf(T) == 32) {
        if (comptime T == u32) return sumU32To64(Acc, src);
        return sumWideningGeneric(T, Acc, src);
    }
    return sum8Portable(T, Acc, src);
}

fn sumU32To64(comptime Acc: type, src: []const u32) Acc {
    const D64 = blocks.Block(u64, .native);
    const lanes = D64.N; // 4 on AVX2 (8 u32/load), 2 on SSE2/NEON (4 u32/load)
    if (comptime lanes < 2) return sumWideningGeneric(u32, Acc, src);

    const In = blocks.Block(u32, .{ .fixed = 2 * lanes });
    const mask: D64.V = @splat(0x0000_0000_FFFF_FFFF);
    var e0: D64.V = @splat(0);
    var o0: D64.V = @splat(0);
    var e1: D64.V = @splat(0);
    var o1: D64.V = @splat(0);
    var offset: usize = 0;

    while (src.len - offset >= 4 * lanes) : (offset += 4 * lanes) {
        const q0: D64.V = @bitCast(In.load(src[offset..]));
        const q1: D64.V = @bitCast(In.load(src[offset + 2 * lanes ..]));
        e0 +%= q0 & mask;
        o0 +%= q0 >> @splat(32);
        e1 +%= q1 & mask;
        o1 +%= q1 >> @splat(32);
    }
    var combined = (e0 +% o0) +% (e1 +% o1);
    while (src.len - offset >= 2 * lanes) : (offset += 2 * lanes) {
        const q: D64.V = @bitCast(In.load(src[offset..]));
        combined +%= (q & mask) +% (q >> @splat(32));
    }
    var result: u64 = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= value;
    return @bitCast(result);
}

// ---------------------------------------------------------------------------
// Portable widening fallbacks (aarch64 NEON, riscv64, wasm32, non-LLVM)
// ---------------------------------------------------------------------------

fn sum16Portable(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const Mid = if (T == u16) u32 else i32;
    const D32 = blocks.Block(Mid, .native);
    if (comptime D32.N <= 1 or @bitSizeOf(Acc) == 32) return sumWideningGeneric(T, Acc, src);

    const In = blocks.Block(T, .{ .fixed = D32.N });
    const ways = 4;
    // Bound 4 * groups * D32.N * 65536 < 2^31 (signed) or 2^32 (unsigned).
    const max_groups: usize = 4096 / D32.N;
    var total: if (T == u16) u64 else i64 = 0;
    var offset: usize = 0;

    while (src.len - offset >= ways * D32.N) {
        var acc: [ways]D32.V = @splat(@splat(0));
        const groups = @min((src.len - offset) / (ways * D32.N), max_groups);
        for (0..groups) |_| {
            inline for (0..ways) |i| acc[i] +%= @as(D32.V, @intCast(In.load(src[offset + i * D32.N ..])));
            offset += ways * D32.N;
        }
        const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        total +%= @reduce(.Add, combined);
    }
    if (src.len - offset >= D32.N) {
        var tail: D32.V = @splat(0);
        while (src.len - offset >= D32.N) : (offset += D32.N)
            tail +%= @as(D32.V, @intCast(In.load(src[offset..])));
        total +%= @reduce(.Add, tail);
    }
    for (src[offset..]) |value| total +%= value;
    return @bitCast(total);
}

fn sum8Portable(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const Mid = if (T == u8) u16 else i16;
    const D16 = blocks.Block(Mid, .native);
    if (comptime D16.N <= 1 or @bitSizeOf(Acc) == 16) return sumWideningGeneric(T, Acc, src);

    const In = blocks.Block(T, .{ .fixed = D16.N });
    const ways = 4;
    // Each lane accumulates <= 32 iterations * 255 = 8160 (u16) or 32*128 = 4096 (i16).
    // Even after combining 4 ways, lane max <= 32640 (u16) or 16384 (i16) - no overflow.
    const max_groups: usize = 32;
    const Wide = if (T == u8) u64 else i64;
    var total: Wide = 0;
    var offset: usize = 0;

    while (src.len - offset >= ways * D16.N) {
        var acc: [ways]D16.V = @splat(@splat(0));
        const groups = @min((src.len - offset) / (ways * D16.N), max_groups);
        for (0..groups) |_| {
            inline for (0..ways) |i| acc[i] +%= @as(D16.V, @intCast(In.load(src[offset + i * D16.N ..])));
            offset += ways * D16.N;
        }
        const combined = (acc[0] +% acc[1]) +% (acc[2] +% acc[3]);
        const W32 = @Vector(D16.N, if (T == u8) u32 else i32);
        total +%= @reduce(.Add, @as(W32, @intCast(combined)));
    }
    if (src.len - offset >= D16.N) {
        var tail: D16.V = @splat(0);
        while (src.len - offset >= D16.N) : (offset += D16.N)
            tail +%= @as(D16.V, @intCast(In.load(src[offset..])));
        const W32 = @Vector(D16.N, if (T == u8) u32 else i32);
        total +%= @reduce(.Add, @as(W32, @intCast(tail)));
    }
    for (src[offset..]) |value| total +%= value;
    return finishModular(Acc, @bitCast(total));
}

fn sumWideningGeneric(comptime T: type, comptime Acc: type, src: []const T) Acc {
    const D = blocks.Block(Acc, .native);
    const Input = blocks.Block(T, .{ .fixed = D.N });
    const ways = 4;
    var accumulators: [ways]D.V = @splat(@splat(0));
    var offset: usize = 0;
    while (src.len - offset >= ways * D.N) : (offset += ways * D.N) {
        inline for (0..ways) |i| accumulators[i] +%= @as(D.V, @intCast(Input.load(src[offset + i * D.N ..])));
    }
    var combined = (accumulators[0] +% accumulators[1]) +% (accumulators[2] +% accumulators[3]);
    while (src.len - offset >= D.N) : (offset += D.N)
        combined +%= @as(D.V, @intCast(Input.load(src[offset..])));
    var result: Acc = @reduce(.Add, combined);
    for (src[offset..]) |value| result +%= @intCast(value);
    return result;
}
