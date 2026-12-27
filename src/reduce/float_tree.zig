//! Exact adjacent-pair floating-point tree sum entry, 0..8 short leaves, and SIMD pair primitives.
const std = @import("std");
const builtin = @import("builtin");
const fold = @import("float_tree_fold.zig");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const has_sse2 = (llvm_x86 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse) and
    std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_avx = llvm_x86 and has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx);

const F32x4 = @Vector(4, f32);
const F32x8 = @Vector(8, f32);
const F64x2 = @Vector(2, f64);
const F64x4 = @Vector(4, f64);

const LeafOps = struct {
    pub const addScalarFn = addScalar;
    pub const addPairAtFn = addPairAt;
    pub const addPairScalarFn = addPairScalar;
    pub const reduce4Fn = reduce4;
    pub const reduce8Fn = reduce8;
    pub const pairAddF32_128Fn = pairAddF32_128;
    pub const hsumF32x4Fn = hsumF32x4;
    pub const pairAddF32AvxFn = pairAddF32Avx;
    pub const hsumPairF32AvxFn = hsumPairF32Avx;
    pub const pairAddF64AvxFn = pairAddF64Avx;
    pub const hsumPairF64AvxFn = hsumPairF64Avx;
    pub const hsum2PairsF64AvxFn = hsum2PairsF64Avx;
};

/// Exact adjacent-pair tree sum with no heap allocation and no recursion.
/// - `0 <= src.len <= 8`: zero-stack, zero-branch-table inline register tree.
/// - `9 <= src.len < chunk`: zero-stack right-to-left register bit-folding (`foldRem*`).
/// - `src.len >= chunk`: iterative binary-counter carry stack (`sumChunkedLong`) + register remainder fold.
pub inline fn sumInline(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    comptime std.debug.assert(T == f32 or T == f64);
    if (src.len > 8) {
        if (comptime has_avx) return fold.sumAvxGt8(LeafOps, T, src);
        if (comptime has_sse2) return fold.sumSse2Gt8(LeafOps, T, src);
        return sumPortable(T, src);
    }
    return sumShort0To8(T, src.ptr, src.len);
}

inline fn sumShort0To8(comptime T: type, ptr: [*]const T, len: usize) T {
    @setFloatMode(.strict);
    if (len == 0) return 0;
    if (len == 1) return ptr[0];
    if (len == 8) return reduce8(T, ptr);
    if (len < 4) {
        const s01 = addPairAt(T, ptr, 0);
        return if (len == 3) s01 + ptr[2] else s01;
    }
    const b4 = reduce4(T, ptr);
    if (len == 4) return b4;
    if (len == 5) return b4 + ptr[4];
    const b2 = addPairAt(T, ptr, 4);
    return b4 + (if (len == 7) b2 + ptr[6] else b2);
}

inline fn addScalar(comptime T: type, a: T, b: T) T {
    @setFloatMode(.strict);
    if (comptime has_avx) {
        const op = if (T == f32) "s" else "d";
        return asm ("vadds" ++ op ++ " %[b], %[a], %[dst]"
            : [dst] "=x" (-> T),
            : [a] "x" (a),
              [b] "x" (b),
        );
    }
    if (comptime llvm_x86 and has_sse2) {
        const op = if (T == f32) "s" else "d";
        var res = a;
        asm ("adds" ++ op ++ " %[b], %[res]"
            : [res] "+x" (res),
            : [b] "x" (b),
        );
        return res;
    }
    return a + b;
}

fn comptimeDispStr(comptime byte_off: isize) []const u8 {
    comptime {
        if (byte_off == 0) return "";
        var buf: [24]u8 = undefined;
        var i: usize = 24;
        var mag: usize = if (byte_off < 0) @intCast(-byte_off) else @intCast(byte_off);
        while (mag > 0) : (mag /= 10) {
            i -= 1;
            buf[i] = @intCast('0' + (mag % 10));
        }
        if (byte_off < 0) {
            i -= 1;
            buf[i] = '-';
        }
        const final = buf[i..24].*;
        return &final;
    }
}

inline fn addPairAt(comptime T: type, ptr: [*]const T, comptime elem_off: isize) T {
    @setFloatMode(.strict);
    const b0 = comptime comptimeDispStr(elem_off * @sizeOf(T));
    const b1 = comptime comptimeDispStr((elem_off + 1) * @sizeOf(T));
    if (comptime has_avx) {
        const op = if (T == f32) "s" else "d";
        return asm ("vmovs" ++ op ++ " " ++ b0 ++ "(%[p]), %[dst]\n\tvadds" ++ op ++ " " ++ b1 ++ "(%[p]), %[dst], %[dst]"
            : [dst] "=x" (-> T),
            : [p] "r" (ptr),
        );
    }
    if (comptime llvm_x86 and has_sse2) {
        const op = if (T == f32) "s" else "d";
        return asm ("movs" ++ op ++ " " ++ b0 ++ "(%[p]), %[dst]\n\tadds" ++ op ++ " " ++ b1 ++ "(%[p]), %[dst]"
            : [dst] "=x" (-> T),
            : [p] "r" (ptr),
        );
    }
    const base: [*]const T = @ptrFromInt(@intFromPtr(ptr) +% @as(usize, @bitCast(elem_off * @sizeOf(T))));
    return base[0] + base[1];
}

inline fn addPairScalar(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return addPairAt(T, ptr, 0);
}

inline fn reduce4At(comptime T: type, ptr: [*]const T, comptime elem_off: isize) T {
    @setFloatMode(.strict);
    return addScalar(T, addPairAt(T, ptr, elem_off), addPairAt(T, ptr, elem_off + 2));
}

pub inline fn reduce4(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return reduce4At(T, ptr, 0);
}

inline fn reduce8At(comptime T: type, ptr: [*]const T, comptime elem_off: isize) T {
    @setFloatMode(.strict);
    if (comptime has_sse2) {
        if (T == f32) {
            const base: [*]const f32 = @ptrFromInt(@intFromPtr(ptr) +% @as(usize, @bitCast(elem_off * @sizeOf(f32))));
            return hsumF32x4(pairAddF32_128(base[0..4].*, base[4..8].*));
        } else if (comptime has_avx) {
            const base: [*]const f64 = @ptrFromInt(@intFromPtr(ptr) +% @as(usize, @bitCast(elem_off * @sizeOf(f64))));
            return hsumPairF64Avx(pairAddF64Avx(base[0..4].*, base[4..8].*));
        }
    }
    const p0 = addPairAt(T, ptr, elem_off + 0);
    const p1 = addPairAt(T, ptr, elem_off + 2);
    const p2 = addPairAt(T, ptr, elem_off + 4);
    const p3 = addPairAt(T, ptr, elem_off + 6);
    const q0 = addScalar(T, p0, p1);
    const q1 = addScalar(T, p2, p3);
    return addScalar(T, q0, q1);
}

/// Exact 8-element adjacent-pair tree leaf using low-latency shuffle+add
/// (avoids slow multi-uop vhaddps/vhaddpd on Intel P/E-cores while staying 100% bit-exact).
pub inline fn reduce8(comptime T: type, ptr: [*]const T) T {
    @setFloatMode(.strict);
    return reduce8At(T, ptr, 0);
}

// ---------------------------------------------------------------------------
// 128-bit & 256-bit shuffle primitives (prevent LLVM vhaddps/vhaddpd and
// scalar load shattering while respecting strict SSE2 / AVX ISA boundaries)
// ---------------------------------------------------------------------------

inline fn vshufps128(a: F32x4, b: F32x4, comptime imm: []const u8) F32x4 {
    return asm ("vshufps $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F32x4),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn vshufpd128(a: F64x2, b: F64x2, comptime imm: []const u8) F64x2 {
    return asm ("vshufpd $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F64x2),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn shufps128(a: F32x4, b: F32x4, comptime imm: []const u8) F32x4 {
    var res = a;
    asm ("shufps $" ++ imm ++ ", %[b], %[res]"
        : [res] "+x" (res),
        : [b] "x" (b),
    );
    return res;
}

inline fn shufpd128(a: F64x2, b: F64x2, comptime imm: []const u8) F64x2 {
    var res = a;
    asm ("shufpd $" ++ imm ++ ", %[b], %[res]"
        : [res] "+x" (res),
        : [b] "x" (b),
    );
    return res;
}

inline fn pairAddF32_128(a: F32x4, b: F32x4) F32x4 {
    @setFloatMode(.strict);
    if (comptime has_neon) {
        return asm ("faddp %[r].4s, %[a].4s, %[b].4s"
            : [r] "=w" (-> F32x4),
            : [a] "w" (a),
              [b] "w" (b),
        );
    }
    if (comptime has_avx) {
        return vshufps128(a, b, "0x88") + vshufps128(a, b, "0xdd");
    } else {
        return shufps128(a, b, "0x88") + shufps128(a, b, "0xdd");
    }
}

inline fn pairAddF64_128(a: F64x2, b: F64x2) F64x2 {
    @setFloatMode(.strict);
    if (comptime has_neon) {
        return asm ("faddp %[r].2d, %[a].2d, %[b].2d"
            : [r] "=w" (-> F64x2),
            : [a] "w" (a),
              [b] "w" (b),
        );
    }
    if (comptime has_avx) {
        return vshufpd128(a, b, "0x0") + vshufpd128(a, b, "0x3");
    } else {
        return shufpd128(a, b, "0x0") + shufpd128(a, b, "0x3");
    }
}

inline fn hsumF32x4(v: F32x4) f32 {
    @setFloatMode(.strict);
    if (comptime has_neon) {
        const pairs = asm ("faddp %[r].4s, %[v].4s, %[v].4s"
            : [r] "=w" (-> F32x4),
            : [v] "w" (v),
        );
        return pairs[0] + pairs[1];
    }
    const odd = if (comptime has_avx)
        vshufps128(v, v, "0xf5")
    else
        shufps128(v, v, "0xf5");
    const pairs = v + odd; // [v0+v1, *, v2+v3, *]
    const hi = if (comptime has_avx)
        vshufps128(pairs, pairs, "0xaa")
    else
        shufps128(pairs, pairs, "0xaa");
    return pairs[0] + hi[0];
}

inline fn vshufps256(a: F32x8, b: F32x8, comptime imm: []const u8) F32x8 {
    return asm ("vshufps $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F32x8),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn vshufpd256(a: F64x4, b: F64x4, comptime imm: []const u8) F64x4 {
    return asm ("vshufpd $" ++ imm ++ ", %[b], %[a], %[dst]"
        : [dst] "=x" (-> F64x4),
        : [a] "x" (a),
          [b] "x" (b),
    );
}

inline fn pairAddF32Avx(a: F32x8, b: F32x8) F32x8 {
    @setFloatMode(.strict);
    return vshufps256(a, b, "0x88") + vshufps256(a, b, "0xdd");
}

inline fn hsumPairF32Avx(p01: F32x8) f32 {
    @setFloatMode(.strict);
    const q = p01 + vshufps256(p01, p01, "0xf5");
    const lo: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 0, 1, 2, 3 });
    const hi: F32x4 = @shuffle(f32, q, undefined, [4]i32{ 4, 5, 6, 7 });
    const r = lo + hi;
    return r[0] + r[2];
}

inline fn pairAddF64Avx(a: F64x4, b: F64x4) F64x4 {
    @setFloatMode(.strict);
    return vshufpd256(a, b, "0x0") + vshufpd256(a, b, "0xf");
}

inline fn hsumPairF64Avx(p01: F64x4) f64 {
    @setFloatMode(.strict);
    const lo: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
    const hi: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
    const s2 = lo + hi;
    return s2[0] + s2[1];
}

inline fn hsum2PairsF64Avx(p01: F64x4, p23: F64x4) f64 {
    @setFloatMode(.strict);
    const lo01: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 0, 1 });
    const hi01: F64x2 = @shuffle(f64, p01, undefined, [2]i32{ 2, 3 });
    const q01 = lo01 + hi01;
    const lo23: F64x2 = @shuffle(f64, p23, undefined, [2]i32{ 0, 1 });
    const hi23: F64x2 = @shuffle(f64, p23, undefined, [2]i32{ 2, 3 });
    const q23 = lo23 + hi23;
    const r2 = pairAddF64_128(q01, q23);
    return r2[0] + r2[1];
}

// ---------------------------------------------------------------------------
// Portable SIMD exact pairwise tree (aarch64, riscv64, wasm32, non-LLVM)
// ---------------------------------------------------------------------------

inline fn pairAddPortable(comptime T: type, comptime W: usize, a: @Vector(W, T), b: @Vector(W, T)) @Vector(W, T) {
    @setFloatMode(.strict);
    const even_mask = comptime blk: {
        var m: [W]i32 = undefined;
        for (0..W / 2) |i| {
            m[i] = @intCast(2 * i);
            m[W / 2 + i] = -@as(i32, @intCast(2 * i)) - 1;
        }
        break :blk m;
    };
    const odd_mask = comptime blk: {
        var m: [W]i32 = undefined;
        for (0..W / 2) |i| {
            m[i] = @intCast(2 * i + 1);
            m[W / 2 + i] = -@as(i32, @intCast(2 * i + 1)) - 1;
        }
        break :blk m;
    };
    return @shuffle(T, a, b, even_mask) + @shuffle(T, a, b, odd_mask);
}

fn sumPortable(comptime T: type, src: []const T) T {
    @setFloatMode(.strict);
    const W: usize = if (T == f32) 4 else 2;
    const V = @Vector(W, T);
    const chunk: usize = 4 * W; // 16 for f32, 8 for f64
    var stack: [64]T = undefined;
    var sp: usize = 0;
    var offset: usize = 0;
    var chunks: usize = 0;

    while (src.len - offset >= chunk) : (offset += chunk) {
        const p = src.ptr + offset;
        const p01 = pairAddPortable(T, W, @as(V, p[0..W].*), @as(V, p[W .. 2 * W].*));
        const p23 = pairAddPortable(T, W, @as(V, p[2 * W .. 3 * W].*), @as(V, p[3 * W .. 4 * W].*));
        const q = pairAddPortable(T, W, p01, p23);
        const s: T = if (W == 4) (q[0] + q[1]) + (q[2] + q[3]) else q[0] + q[1];
        var cur = s;
        chunks += 1;
        var c = chunks;
        while ((c & 1) == 0) : (c >>= 1) {
            sp -= 1;
            cur = stack[sp] + cur;
        }
        stack[sp] = cur;
        sp += 1;
    }

    const rem = src.len - offset;
    var end = src.ptr + src.len;
    var acc: T = undefined;
    var has_acc = false;
    if (rem & 1 != 0) {
        end -= 1;
        acc = end[0];
        has_acc = true;
    }
    if (rem & 2 != 0) {
        end -= 2;
        const b = end[0] + end[1];
        acc = if (has_acc) b + acc else b;
        has_acc = true;
    }
    if (rem & 4 != 0) {
        end -= 4;
        const b = reduce4(T, end);
        acc = if (has_acc) b + acc else b;
        has_acc = true;
    }
    if (T == f32 and (rem & 8 != 0)) {
        end -= 8;
        const b = reduce8(T, end);
        acc = if (has_acc) b + acc else b;
        has_acc = true;
    }
    if (!has_acc) {
        sp -= 1;
        acc = stack[sp];
    }
    while (sp > 0) {
        sp -= 1;
        acc = stack[sp] + acc;
    }
    return acc;
}
