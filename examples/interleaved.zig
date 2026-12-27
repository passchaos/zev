const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

const is_x86_64 = builtin.cpu.arch == .x86_64;
const llvm_x86 = is_x86_64 and builtin.zig_backend == .stage2_llvm;
const x86_ssse3 = is_x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const x86_avx2 = is_x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
const arm_neon = builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const wasm_simd128 = (builtin.cpu.arch == .wasm32 or builtin.cpu.arch == .wasm64) and
    std.Target.wasm.featureSetHas(builtin.cpu.features, .simd128);
const has_byte_shuffle = x86_ssse3 or arm_neon or wasm_simd128 or builtin.cpu.arch == .riscv64;

const Bytes8 = @Vector(8, u8);
const Bytes16 = @Vector(16, u8);
const F32x4 = @Vector(4, f32);
const F32x8 = @Vector(8, f32);

fn disjoint(comptime T: type, a: []const T, b: []const T) bool {
    if (a.len == 0 or b.len == 0) return true;
    const ap = @intFromPtr(a.ptr);
    const bp = @intFromPtr(b.ptr);
    return if (ap <= bp) bp - ap >= a.len * @sizeOf(T) else ap - bp >= b.len * @sizeOf(T);
}

inline fn checkAlias(comptime T: type, a: []const T, b: []const T) void {
    if (comptime builtin.mode == .Debug or builtin.mode == .ReleaseSafe) {
        std.debug.assert(a.ptr == b.ptr or disjoint(T, a, b));
    }
}

inline fn checkDisjoint(comptime T: type, a: []const T, b: []const T) void {
    if (comptime builtin.mode == .Debug or builtin.mode == .ReleaseSafe) {
        std.debug.assert(disjoint(T, a, b));
    }
}

inline fn readVec(comptime V: type, src: []const u8) V {
    const len = @typeInfo(V).vector.len * @sizeOf(@typeInfo(V).vector.child);
    std.debug.assert(src.len >= len);
    if (comptime len == 8) return @bitCast(src[0..8].*);
    comptime std.debug.assert(@sizeOf(V) == len);
    return @as(*align(1) const V, @ptrCast(src.ptr)).*;
}

inline fn writeVec(comptime V: type, dst: []u8, value: V) void {
    const len = @typeInfo(V).vector.len * @sizeOf(@typeInfo(V).vector.child);
    std.debug.assert(dst.len >= len);
    if (comptime len == 8) {
        dst[0..8].* = @bitCast(value);
        return;
    }
    comptime std.debug.assert(@sizeOf(V) == len);
    @as(*align(1) V, @ptrCast(dst.ptr)).* = value;
}

inline fn swapRgbaScalar4(src: []const u8, dst: []u8) void {
    const value = std.mem.readInt(u32, src[0..4], .little);
    std.mem.writeInt(u32, dst[0..4], std.math.rotr(u32, @byteSwap(value), 8), .little);
}

inline fn swapRgbaVec(comptime D: type, raw: D.V) D.V {
    if (comptime has_byte_shuffle) {
        const indices = comptime blk: {
            var m: [D.N]usize = undefined;
            for (0..D.N / 4) |p| {
                m[p * 4 + 0] = p * 4 + 2;
                m[p * 4 + 1] = p * 4 + 1;
                m[p * 4 + 2] = p * 4 + 0;
                m[p * 4 + 3] = p * 4 + 3;
            }
            break :blk m;
        };
        return D.shuffle(raw, indices);
    }
    const Words = D.repartition(u32);
    const w = D.bitReinterpret(u32, raw);
    const rb_mask = Words.splat(0x00ff_00ff);
    const ga = w & ~rb_mask;
    const rb = (Words.shiftLeft(w, 16) | Words.shiftRight(w, 16)) & rb_mask;
    return Words.bitReinterpret(u8, ga | rb);
}

inline fn swapRgbaSub32(input: []const u8, output: []u8, start: usize, bytes: usize) usize {
    const D16 = z.Block(u8, .{ .fixed = 16 });
    const D8 = z.Block(u8, .{ .fixed = 8 });
    var off = start;
    if (bytes & 16 != 0) {
        writeVec(Bytes16, output[off..], swapRgbaVec(D16, readVec(Bytes16, input[off..])));
        off += 16;
    }
    if (bytes & 8 != 0) {
        writeVec(Bytes8, output[off..], swapRgbaVec(D8, readVec(Bytes8, input[off..])));
        off += 8;
    }
    if (bytes & 4 != 0) swapRgbaScalar4(input[off..], output[off..]);
    return bytes;
}

/// Swap red and blue in complete RGBA frames, preserving alpha. Exact in-place
/// or disjoint output is allowed. Partial trailing frames and the output suffix
/// remain untouched.
pub inline fn swapRgba(src: []const u8, out: []u8) usize {
    const bytes = @min(src.len, out.len) / 4 * 4;
    const input = src[0..bytes];
    const output = out[0..bytes];
    checkAlias(u8, input, output);

    const W = if (x86_avx2) 32 else 16;
    const D = z.Block(u8, .{ .fixed = W });

    if (bytes >= 64) {
        var offset: usize = 0;
        while (bytes - offset >= 4 * W) : (offset += 4 * W) {
            var blocks: [4]D.V = undefined;
            inline for (0..4) |k| blocks[k] = swapRgbaVec(D, readVec(D.V, input[offset + k * W ..]));
            inline for (0..4) |k| writeVec(D.V, output[offset + k * W ..], blocks[k]);
        }
        if (offset == bytes) return bytes;
        if (bytes - offset == 4) {
            swapRgbaScalar4(input[offset..], output[offset..]);
            return bytes;
        }
        if (comptime W == 32) {
            if (bytes & 64 != 0) {
                const a = swapRgbaVec(D, readVec(D.V, input[offset..]));
                const b = swapRgbaVec(D, readVec(D.V, input[offset + 32 ..]));
                writeVec(D.V, output[offset..], a);
                writeVec(D.V, output[offset + 32 ..], b);
                offset += 64;
                if (offset == bytes) return bytes;
                if (bytes - offset == 4) {
                    swapRgbaScalar4(input[offset..], output[offset..]);
                    return bytes;
                }
            }
            if (bytes & 32 != 0) {
                writeVec(D.V, output[offset..], swapRgbaVec(D, readVec(D.V, input[offset..])));
                offset += 32;
                if (offset == bytes) return bytes;
            }
            return swapRgbaSub32(input, output, offset, bytes);
        }
        if (bytes & 32 != 0) {
            const a = swapRgbaVec(D, readVec(D.V, input[offset..]));
            const b = swapRgbaVec(D, readVec(D.V, input[offset + 16 ..]));
            writeVec(D.V, output[offset..], a);
            writeVec(D.V, output[offset + 16 ..], b);
            offset += 32;
        }
        return swapRgbaSub32(input, output, offset, bytes);
    }

    if (bytes < 32) {
        if (bytes < 8) {
            if (bytes == 4) swapRgbaScalar4(input, output);
            return bytes;
        }
        return swapRgbaSub32(input, output, 0, bytes);
    }
    if (comptime W == 32) {
        writeVec(D.V, output[0..], swapRgbaVec(D, readVec(D.V, input[0..])));
    } else {
        const a = swapRgbaVec(D, readVec(D.V, input[0..]));
        const b = swapRgbaVec(D, readVec(D.V, input[16..]));
        writeVec(D.V, output[0..], a);
        writeVec(D.V, output[16..], b);
    }
    if (bytes == 32) return 32;
    return swapRgbaSub32(input, output, 32, bytes);
}

inline fn shlBytes16(v: Bytes16, comptime n: usize) Bytes16 {
    const mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i < n) ~@as(i32, 0) else @intCast(i - n);
        break :blk m;
    };
    return @shuffle(u8, v, @as(Bytes16, @splat(0)), mask);
}

inline fn shrBytes16(v: Bytes16, comptime n: usize) Bytes16 {
    const mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i + n < 16) @intCast(i + n) else ~@as(i32, 0);
        break :blk m;
    };
    return @shuffle(u8, v, @as(Bytes16, @splat(0)), mask);
}

inline fn pshufbZero16(v: Bytes16, comptime pat16: [16]i8) Bytes16 {
    @setEvalBranchQuota(4000);
    if (!@inComptime() and comptime llvm_x86 and x86_ssse3) {
        const idx16: Bytes16 = comptime blk: {
            var m: [16]u8 = undefined;
            for (0..16) |i| m[i] = if (pat16[i] < 0) 0x80 else @intCast(pat16[i]);
            break :blk m;
        };
        return @extern(*const fn (Bytes16, Bytes16) callconv(.c) Bytes16, .{
            .name = "llvm.x86.ssse3.pshuf.b.128",
        })(v, idx16);
    }
    const mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (pat16[i] < 0) ~@as(i32, 0) else @intCast(pat16[i]);
        break :blk m;
    };
    return @shuffle(u8, v, @as(Bytes16, @splat(0)), mask);
}

const rgb_m100: Bytes16 = .{ 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff };
const rgb_m010: Bytes16 = .{ 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0 };
const rgb_m001: Bytes16 = .{ 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 0 };

inline fn swapRgbRows16(r0: Bytes16, r1: Bytes16, r2: Bytes16) [3]Bytes16 {
    if (comptime x86_ssse3) {
        const o0 = pshufbZero16(r0, .{ 2, 1, 0, 5, 4, 3, 8, 7, 6, 11, 10, 9, 14, 13, 12, -1 }) |
            pshufbZero16(r1, .{ -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 1 });
        const m02: Bytes16 = @bitCast(@shuffle(
            u32,
            @as(@Vector(4, u32), @bitCast(r0)),
            @as(@Vector(4, u32), @bitCast(r2)),
            [4]i32{ ~@as(i32, 0), 1, 2, 3 },
        ));
        const o1 = pshufbZero16(r1, .{ 0, -1, 4, 3, 2, 7, 6, 5, 10, 9, 8, 13, 12, 11, -1, 15 }) |
            pshufbZero16(m02, .{ -1, 15, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, -1 });
        const o2 = pshufbZero16(r2, .{ -1, 3, 2, 1, 6, 5, 4, 9, 8, 7, 12, 11, 10, 15, 14, 13 }) |
            pshufbZero16(r1, .{ 14, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 });
        return .{ o0, o1, o2 };
    }
    const o0 = ((shrBytes16(r0, 2) | shlBytes16(r1, 14)) & rgb_m100) | (r0 & rgb_m010) | (shlBytes16(r0, 2) & rgb_m001);
    const o1 = ((shrBytes16(r1, 2) | shlBytes16(r2, 14)) & rgb_m001) | (r1 & rgb_m100) | ((shlBytes16(r1, 2) | shrBytes16(r0, 14)) & rgb_m010);
    const o2 = (shrBytes16(r2, 2) & rgb_m010) | (r2 & rgb_m001) | ((shlBytes16(r2, 2) | shrBytes16(r1, 14)) & rgb_m100);
    return .{ o0, o1, o2 };
}

inline fn swapRgb48(src: []const u8, dst: []u8) void {
    const o = swapRgbRows16(readVec(Bytes16, src[0..]), readVec(Bytes16, src[16..]), readVec(Bytes16, src[32..]));
    writeVec(Bytes16, dst[0..], o[0]);
    writeVec(Bytes16, dst[16..], o[1]);
    writeVec(Bytes16, dst[32..], o[2]);
}

inline fn swapRgb24(src: []const u8, dst: []u8) void {
    const lo = readVec(Bytes16, src[0..]);
    const hi_q = std.mem.readInt(u64, src[16..24], .little);
    const hi: Bytes16 = @bitCast(@Vector(2, u64){ hi_q, 0 });
    const o0 = if (comptime x86_ssse3)
        pshufbZero16(lo, .{ 2, 1, 0, 5, 4, 3, 8, 7, 6, 11, 10, 9, 14, 13, 12, -1 }) |
            pshufbZero16(hi, .{ -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 1 })
    else
        ((shrBytes16(lo, 2) | shlBytes16(hi, 14)) & rgb_m100) | (lo & rgb_m010) | (shlBytes16(lo, 2) & rgb_m001);
    const o1 = if (comptime x86_ssse3)
        pshufbZero16(hi, .{ 0, -1, 4, 3, 2, 7, 6, 5, -1, -1, -1, -1, -1, -1, -1, -1 }) |
            pshufbZero16(lo, .{ -1, 15, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 })
    else
        (shrBytes16(hi, 2) & rgb_m001) | (hi & rgb_m100) | ((shlBytes16(hi, 2) | shrBytes16(lo, 14)) & rgb_m010);
    writeVec(Bytes16, dst[0..], o0);
    std.mem.writeInt(u64, dst[16..24], @as(@Vector(2, u64), @bitCast(o1))[0], .little);
}

inline fn swapRgb3(src: []const u8, dst: []u8) void {
    const r = src[0];
    const g = src[1];
    const b = src[2];
    dst[0] = b;
    dst[1] = g;
    dst[2] = r;
}

fn swapRgbX86(input: []const u8, output: []u8) usize {
    const bytes = input.len;
    if (bytes < 12) {
        if (bytes >= 6) {
            swapRgb3(input[0..], output[0..]);
            swapRgb3(input[3..], output[3..]);
            if (bytes == 9) swapRgb3(input[6..], output[6..]);
        } else if (bytes == 3) {
            swapRgb3(input[0..], output[0..]);
        }
        return bytes;
    }
    var offset: usize = 0;
    while (bytes - offset >= 96) : (offset += 96) {
        swapRgb48(input[offset..], output[offset..]);
        swapRgb48(input[offset + 48 ..], output[offset + 48 ..]);
    }
    if (bytes - offset >= 48) {
        swapRgb48(input[offset..], output[offset..]);
        offset += 48;
    }
    if (bytes - offset >= 24) {
        swapRgb24(input[offset..], output[offset..]);
        offset += 24;
    }
    if (bytes - offset >= 12) {
        inline for (0..4) |k| swapRgb3(input[offset + k * 3 ..], output[offset + k * 3 ..]);
        offset += 12;
    }
    while (offset < bytes) : (offset += 3) swapRgb3(input[offset..], output[offset..]);
    return bytes;
}

fn swapRgbInterleaved(input: []const u8, output: []u8, frames: usize) usize {
    const D = z.Block(u8, .{ .cap = 16 });
    var chunks = D.chunks(frames);
    while (chunks.full()) |block| {
        var planes = block.loadInterleaved(3, input);
        std.mem.swap(D.V, &planes[0], &planes[2]);
        block.storeInterleaved(3, output, planes);
    }
    if (chunks.tail()) |tail| {
        var planes = tail.loadInterleavedOr(3, input, @splat(0));
        std.mem.swap(D.V, &planes[0], &planes[2]);
        tail.storeInterleaved(3, output, planes);
    }
    return frames * 3;
}

/// Swap red and blue in complete RGB frames. Exact in-place or disjoint output
/// is allowed. Partial trailing frames and the output suffix remain untouched.
pub fn swapRgb(src: []const u8, out: []u8) usize {
    const frames = @min(src.len, out.len) / 3;
    const bytes = frames * 3;
    const input = src[0..bytes];
    const output = out[0..bytes];
    checkAlias(u8, input, output);
    if (comptime is_x86_64) return swapRgbX86(input, output);
    return swapRgbInterleaved(input, output, frames);
}

inline fn storeStereo2(left: []const f32, right: []const f32, out: []f32) void {
    const l2: [2]f32 = left[0..2].*;
    const r2: [2]f32 = right[0..2].*;
    @as(*align(1) F32x4, @ptrCast(out.ptr)).* = .{ l2[0], r2[0], l2[1], r2[1] };
}

inline fn storeStereo4(left: []const f32, right: []const f32, out: []f32) void {
    const l: F32x4 = @as(*align(1) const F32x4, @ptrCast(left.ptr)).*;
    const r: F32x4 = @as(*align(1) const F32x4, @ptrCast(right.ptr)).*;
    @as(*align(1) F32x4, @ptrCast(out.ptr)).* = @shuffle(f32, l, r, [4]i32{ 0, -1, 1, -2 });
    @as(*align(1) F32x4, @ptrCast(out.ptr + 4)).* = @shuffle(f32, l, r, [4]i32{ 2, -3, 3, -4 });
}

inline fn storeStereo8(left: []const f32, right: []const f32, out: []f32) void {
    const l: F32x8 = @as(*align(1) const F32x8, @ptrCast(left.ptr)).*;
    const r: F32x8 = @as(*align(1) const F32x8, @ptrCast(right.ptr)).*;
    const lo = @shuffle(f32, l, r, [8]i32{ 0, -1, 1, -2, 4, -5, 5, -6 });
    const hi = @shuffle(f32, l, r, [8]i32{ 2, -3, 3, -4, 6, -7, 7, -8 });
    @as(*align(1) F32x4, @ptrCast(out.ptr + 0)).* = @shuffle(f32, lo, undefined, [4]i32{ 0, 1, 2, 3 });
    @as(*align(1) F32x4, @ptrCast(out.ptr + 4)).* = @shuffle(f32, hi, undefined, [4]i32{ 0, 1, 2, 3 });
    @as(*align(1) F32x4, @ptrCast(out.ptr + 8)).* = @shuffle(f32, lo, undefined, [4]i32{ 4, 5, 6, 7 });
    @as(*align(1) F32x4, @ptrCast(out.ptr + 12)).* = @shuffle(f32, hi, undefined, [4]i32{ 4, 5, 6, 7 });
}

inline fn storeStereoTail7(left: []const f32, right: []const f32, output: []f32, start: usize, frames: usize) void {
    var off = start;
    if (frames & 4 != 0) {
        storeStereo4(left[off..], right[off..], output[off * 2 ..]);
        off += 4;
    }
    if (frames & 2 != 0) {
        storeStereo2(left[off..], right[off..], output[off * 2 ..]);
        off += 2;
    }
    if (frames & 1 != 0) {
        output[off * 2] = left[off];
        output[off * 2 + 1] = right[off];
    }
}

/// Interleave planar stereo without allocation. Output must be disjoint from
/// both processed inputs. Returns the number of written f32 elements.
pub fn stereo(left: []const f32, right: []const f32, out: []f32) usize {
    const frames = @min(left.len, right.len, out.len / 2);
    const output = out[0 .. frames * 2];
    checkDisjoint(f32, left[0..frames], output);
    checkDisjoint(f32, right[0..frames], output);

    if (comptime !is_x86_64) {
        const D = z.Block(f32, .{ .cap = 4 });
        var chunks = D.chunks(frames);
        while (chunks.full()) |block| {
            block.storeInterleaved(2, output, .{ block.load(left), block.load(right) });
        }
        if (chunks.tail()) |tail| {
            tail.storeInterleaved(2, output, .{ tail.loadOr(left, 0), tail.loadOr(right, 0) });
        }
        return frames * 2;
    }

    if (frames == 0) return 0;
    if (frames < 4) {
        if (frames == 1) {
            output[0] = left[0];
            output[1] = right[0];
            return 2;
        }
        storeStereo2(left[0..], right[0..], output[0..]);
        if (frames == 3) {
            output[4] = left[2];
            output[5] = right[2];
        }
        return frames * 2;
    }

    if (comptime x86_avx2) {
        if (frames < 8) {
            storeStereo4(left[0..], right[0..], output[0..]);
            storeStereoTail7(left, right, output, 4, frames & 3);
            return frames * 2;
        }
        var offset: usize = 0;
        while (frames - offset >= 16) : (offset += 16) {
            storeStereo8(left[offset..], right[offset..], output[offset * 2 ..]);
            storeStereo8(left[offset + 8 ..], right[offset + 8 ..], output[(offset + 8) * 2 ..]);
        }
        if (frames & 8 != 0) {
            storeStereo8(left[offset..], right[offset..], output[offset * 2 ..]);
            offset += 8;
        }
        if (offset < frames) storeStereoTail7(left, right, output, offset, frames);
        return frames * 2;
    }

    var offset: usize = 0;
    while (frames - offset >= 8) : (offset += 8) {
        storeStereo4(left[offset..], right[offset..], output[offset * 2 ..]);
        storeStereo4(left[offset + 4 ..], right[offset + 4 ..], output[(offset + 4) * 2 ..]);
    }
    if (offset < frames) storeStereoTail7(left, right, output, offset, frames);
    return frames * 2;
}
