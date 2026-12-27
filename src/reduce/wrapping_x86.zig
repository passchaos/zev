const std = @import("std");
const builtin = @import("builtin");

const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_neon = builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
    builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const has_sse2 = (llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2)) or has_neon;
const has_avx2 = llvm_x86 and has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub const supported = has_sse2;

const U8x16 = @Vector(16, u8);
const U16x8 = @Vector(8, u16);
const U64x2 = @Vector(2, u64);

// Shared 96-byte mask window: [0..32)=0x00, [32..64)=0xFF, [64..96)=0x00.
// - Tail masks live strictly in the first 64B cache line (including
//   byte_count == vec_bytes -> all 0xFF, enabling unified len <= 2*N handling).
// - Head masks [32..96) support branchless 32B/16B alignment in bulk loops.
const MASK_TABLE align(64) = ([_]u8{0x00} ** 32) ++ ([_]u8{0xFF} ** 32) ++ ([_]u8{0x00} ** 32);

inline fn loadV(comptime V: type, ptr: [*]const @typeInfo(V).vector.child) V {
    return @as(*align(1) const V, @ptrCast(ptr)).*;
}

inline fn loadAligned(
    comptime align_bytes: usize,
    comptime V: type,
    ptr: [*]align(align_bytes) const @typeInfo(V).vector.child,
) V {
    return @as(*align(align_bytes) const V, @ptrCast(ptr)).*;
}

// High `byte_count` bytes 0xFF, low `vec_bytes - byte_count` bytes 0x00 (1 <= byte_count <= vec_bytes).
inline fn loadTailMask(comptime vec_bytes: usize, comptime V: type, byte_count: usize) V {
    return @as(*align(1) const V, @ptrCast(&MASK_TABLE[(32 - vec_bytes) + byte_count])).*;
}

// Low `vec_bytes - mis` bytes 0xFF, high `mis` bytes 0x00 (0 <= mis < vec_bytes).
inline fn loadHeadMask(comptime vec_bytes: usize, comptime V: type, mis: usize) V {
    return @as(*align(1) const V, @ptrCast(&MASK_TABLE[(64 - vec_bytes) + mis])).*;
}

inline fn psadBw128(zero: U8x16, value: U8x16) U64x2 {
    if (comptime has_neon) {
        return .{ @import("../intrinsics/aarch64.zig").sumU8(value), 0 };
    }
    return @extern(*const fn (U8x16, U8x16) callconv(.c) U64x2, .{
        .name = "llvm.x86.sse2.psad.bw",
    })(zero, value);
}

inline fn hsumU8x16(v: U8x16) u8 {
    if (comptime has_neon) return @reduce(.Add, v);
    const hi: U8x16 = @bitCast(@shuffle(u64, @as(U64x2, @bitCast(v)), undefined, [2]i32{ 1, 1 }));
    const s = psadBw128(@splat(0), v +% hi);
    return @truncate(s[0]);
}

inline fn hsumU16x8(v: U16x8) u16 {
    const hi: U16x8 = @bitCast(@shuffle(u64, @as(U64x2, @bitCast(v)), undefined, [2]i32{ 1, 1 }));
    const q: u64 = @as(U64x2, @bitCast(v +% hi))[0];
    return @truncate((q +% (q >> 32)) +% ((q >> 16) +% (q >> 48)));
}

inline fn hsumVec(comptime T: type, v: anytype) T {
    const N = @typeInfo(@TypeOf(v)).vector.len;
    if (comptime T == u8 and N == 16) return hsumU8x16(v);
    if (comptime T == u16 and N == 8) return hsumU16x8(v);
    if (comptime T == u16 and N == 16) {
        const lo: U16x8 = @shuffle(u16, v, undefined, [8]i32{ 0, 1, 2, 3, 4, 5, 6, 7 });
        const hi: U16x8 = @shuffle(u16, v, undefined, [8]i32{ 8, 9, 10, 11, 12, 13, 14, 15 });
        return hsumU16x8(lo +% hi);
    }
    return @reduce(.Add, v);
}

// Call the cold bulk helper without tail-call conversion so LLVM's ShrinkWrapPass
// places the frame-pointer prologue exclusively inside the cold bulk branch,
// keeping every short and medium path frame-pointer-free.
inline fn callColdLong(comptime vec_bytes: usize, comptime T: type, ptr: [*]const T, len: usize) T {
    var r = @call(.never_inline, sumVecLong, .{ vec_bytes, T, ptr, len });
    asm volatile (""
        : [r] "+r" (r),
    );
    return r;
}

/// Same-width wrapping sum for all 8 integer types (`u8/i8/u16/i16/u32/i32/u64/i64`).
/// Two's complement modular addition mod 2^k is bit-identical between signed `iK`
/// and unsigned `uK`, so only 4 physical kernels serve all 8 types.
pub inline fn sum(comptime T: type, src: []const T) T {
    return switch (@bitSizeOf(T)) {
        8 => @bitCast(sumU8(@ptrCast(src.ptr), src.len)),
        16 => @bitCast(sumU16(@ptrCast(src.ptr), src.len)),
        32 => @bitCast(sumU32(@ptrCast(src.ptr), src.len)),
        64 => @bitCast(sumU64(@ptrCast(src.ptr), src.len)),
        else => unreachable,
    };
}

// ============================================================================
// Short scalar/SWAR/128-bit helpers (zero YMM, zero vzeroupper, guard-safe)
// ============================================================================

inline fn sumTiny7(comptime T: type, ptr: [*]const T, len: usize) T {
    const W = if (@bitSizeOf(T) < 32) u32 else T;
    if (len < 4) {
        if (len == 0) return 0;
        var s: W = ptr[0];
        if (len >= 2) {
            s +%= ptr[1];
            if (len == 3) s +%= ptr[2];
        }
        return @truncate(s);
    }
    var a: W = @as(W, ptr[0]) +% ptr[1];
    var b: W = @as(W, ptr[2]) +% ptr[3];
    if (len == 4) return @truncate(a +% b);
    if (len >= 6) {
        a +%= @as(W, ptr[4]) +% ptr[5];
        if (len == 7) b +%= ptr[6];
    } else {
        a +%= ptr[4];
    }
    return @truncate(a +% b);
}

inline fn sumU8Short(ptr: [*]const u8, len: usize) u8 {
    if (len >= 16) {
        var v = loadV(U8x16, ptr);
        if (len > 16) {
            v +%= loadV(U8x16, ptr + len - 16) & loadTailMask(16, U8x16, len - 16);
        }
        return hsumU8x16(v);
    }
    if (len >= 8) {
        const w0: u64 = @as(*align(1) const u64, @ptrCast(ptr)).*;
        const m: u64 = 0x00FF_00FF_00FF_00FF;
        var p = (w0 & m) +% ((w0 >> 8) & m);
        if (len > 8) {
            const shift: u6 = @intCast((16 - len) * 8);
            const w1: u64 = @as(*align(1) const u64, @ptrCast(ptr + len - 8)).* >> shift;
            p +%= (w1 & m) +% ((w1 >> 8) & m);
        }
        return @truncate((p *% 0x0001_0001_0001_0001) >> 48);
    }
    return sumTiny7(u8, ptr, len);
}

inline fn sumU16Short(ptr: [*]const u16, len: usize) u16 {
    if (len >= 8) {
        var v = loadV(U16x8, ptr);
        if (len > 8) {
            v +%= loadV(U16x8, ptr + len - 8) & loadTailMask(16, U16x8, (len - 8) * 2);
        }
        return hsumU16x8(v);
    }
    return sumTiny7(u16, ptr, len);
}

// ============================================================================
// Width entry dispatchers
// ============================================================================

inline fn sumU8(ptr: [*]const u8, len: usize) u8 {
    if (comptime has_avx2) {
        if (len < 32) return sumU8Short(ptr, len);
        if (len >= 512) return callColdLong(32, u8, ptr, len);
        return sumVecMed(32, u8, ptr, len);
    }
    if (len < 16) return sumU8Short(ptr, len);
    if (len >= 256) return callColdLong(16, u8, ptr, len);
    return sumVecMed(16, u8, ptr, len);
}

inline fn sumU16(ptr: [*]const u16, len: usize) u16 {
    if (comptime has_avx2) {
        if (len < 16) return sumU16Short(ptr, len);
        if (len >= 256) return callColdLong(32, u16, ptr, len);
        return sumVecMed(32, u16, ptr, len);
    }
    if (len < 8) return sumTiny7(u16, ptr, len);
    if (len >= 128) return callColdLong(16, u16, ptr, len);
    return sumVecMed(16, u16, ptr, len);
}

inline fn sumU32(ptr: [*]const u32, len: usize) u32 {
    if (comptime has_avx2) {
        if (len < 8) return sumTiny7(u32, ptr, len);
        if (len >= 128) return callColdLong(32, u32, ptr, len);
        return sumVecMed(32, u32, ptr, len);
    }
    if (len < 8) return sumTiny7(u32, ptr, len);
    if (len >= 64) return callColdLong(16, u32, ptr, len);
    return sumVecMed(16, u32, ptr, len);
}

inline fn sumU64(ptr: [*]const u64, len: usize) u64 {
    if (comptime has_avx2) {
        if (len < 8) return sumTiny7(u64, ptr, len);
        if (len >= 64) return callColdLong(32, u64, ptr, len);
        return sumVecMed(32, u64, ptr, len);
    }
    if (len < 8) return sumTiny7(u64, ptr, len);
    if (len >= 32) return callColdLong(16, u64, ptr, len);
    return sumVecMed(16, u64, ptr, len);
}

// ============================================================================
// Pure-leaf medium path (N .. 16*N - 1) and aligned 8-vector bulk (>= 16*N)
// ============================================================================

// Pure-leaf, zero-loop medium path (N <= len < 16*N).
// Loop-free and asm-free so LLVM shrink-wrapping avoids any frame pointer push
// on short and medium inputs.
inline fn sumVecMed(comptime vec_bytes: usize, comptime T: type, ptr: [*]const T, len: usize) T {
    const elem_size = @sizeOf(T);
    const N = vec_bytes / elem_size;
    const V = @Vector(N, T);

    // 1..2 vectors: tiny fallthrough with unified masked tail (k == vec_bytes -> all 0xFF).
    if (len <= 2 * N) {
        var v0 = loadV(V, ptr);
        if (len > N) {
            v0 +%= loadV(V, ptr + len - N) & loadTailMask(vec_bytes, V, (len - N) * elem_size);
        }
        return hsumVec(T, v0);
    }
    // 4..15 vectors: load-initialized 4-way + up to two 4-way blocks.
    if (len >= 4 * N) {
        var a0 = loadV(V, ptr);
        var a1 = loadV(V, ptr + N);
        var a2 = loadV(V, ptr + 2 * N);
        var a3 = loadV(V, ptr + 3 * N);
        if (len > 4 * N) {
            var p = ptr + 4 * N;
            var rem = len - 4 * N;
            if (rem >= 4 * N) {
                a0 +%= loadV(V, p);
                a1 +%= loadV(V, p + N);
                a2 +%= loadV(V, p + 2 * N);
                a3 +%= loadV(V, p + 3 * N);
                p += 4 * N;
                rem -= 4 * N;
                if (rem >= 4 * N) {
                    a0 +%= loadV(V, p);
                    a1 +%= loadV(V, p + N);
                    a2 +%= loadV(V, p + 2 * N);
                    a3 +%= loadV(V, p + 3 * N);
                    p += 4 * N;
                    rem -= 4 * N;
                }
            }
            if (rem != 0) {
                if (rem >= 2 * N) {
                    a0 +%= loadV(V, p);
                    a1 +%= loadV(V, p + N);
                    p += 2 * N;
                    rem -= 2 * N;
                }
                if (rem >= N) {
                    a2 +%= loadV(V, p);
                    rem -= N;
                }
                if (rem != 0) {
                    a3 +%= loadV(V, ptr + len - N) & loadTailMask(vec_bytes, V, rem * elem_size);
                }
            }
        }
        return hsumVec(T, (a0 +% a1) +% (a2 +% a3));
    }
    // 2..4 vectors exclusive: 2-way parallel.
    var v0 = loadV(V, ptr);
    var v1 = loadV(V, ptr + N);
    if (len <= 3 * N) {
        v0 +%= loadV(V, ptr + len - N) & loadTailMask(vec_bytes, V, (len - 2 * N) * elem_size);
    } else {
        v0 +%= loadV(V, ptr + 2 * N);
        v1 +%= loadV(V, ptr + len - N) & loadTailMask(vec_bytes, V, (len - 3 * N) * elem_size);
    }
    return hsumVec(T, v0 +% v1);
}

// Precondition: len >= 16 * N (512B for AVX2, 256B for SSE2).
// Aligns the bulk pointer to `vec_bytes` (skipping the head mask when already aligned)
// and runs an 8-vector (256B AVX2 / 128B SSE2) base-pointer 4-way loop:
// - Base-only addressing keeps all 8 loads micro-fused on Golden Cove (3 loads/cycle)
//   and emits memory-operand `padd* disp(%reg), %xmm` on SSE2.
// - 256B AVX2 stride stays within Gracemont's L1D IP-stride prefetcher window on L2 arrays.
fn sumVecLong(comptime vec_bytes: usize, comptime T: type, ptr: [*]const T, len: usize) T {
    const elem_size = @sizeOf(T);
    const elem_shift = comptime std.math.log2_int(usize, elem_size);
    const N = vec_bytes / elem_size;
    const V = @Vector(N, T);

    var a0: V = undefined;
    var p: [*]align(vec_bytes) const T = undefined;
    var rem: usize = undefined;

    const mis = @intFromPtr(ptr) & (vec_bytes - 1);
    if (mis == 0) {
        p = @alignCast(ptr);
        a0 = loadAligned(vec_bytes, V, p);
        p += N;
        rem = len - N;
    } else {
        const adv = (vec_bytes - mis) >> elem_shift;
        a0 = loadV(V, ptr) & loadHeadMask(vec_bytes, V, mis);
        p = @alignCast(ptr + adv);
        rem = len - adv;
        a0 +%= loadAligned(vec_bytes, V, p);
        p += N;
        rem -= N;
    }

    var a1 = loadAligned(vec_bytes, V, p);
    var a2 = loadAligned(vec_bytes, V, p + N);
    var a3 = loadAligned(vec_bytes, V, p + 2 * N);
    p += 3 * N;
    rem -= 3 * N;

    // Guaranteed rem >= 11 * N >= 8 * N since len >= 16 * N and adv <= N.
    const end8 = p + (rem & ~@as(usize, 8 * N - 1));
    rem &= (8 * N - 1);
    while (p != end8) {
        a0 +%= loadAligned(vec_bytes, V, p);
        a1 +%= loadAligned(vec_bytes, V, p + N);
        a2 +%= loadAligned(vec_bytes, V, p + 2 * N);
        a3 +%= loadAligned(vec_bytes, V, p + 3 * N);
        a0 +%= loadAligned(vec_bytes, V, p + 4 * N);
        a1 +%= loadAligned(vec_bytes, V, p + 5 * N);
        a2 +%= loadAligned(vec_bytes, V, p + 6 * N);
        a3 +%= loadAligned(vec_bytes, V, p + 7 * N);
        p += 8 * N;
        asm volatile (""
            : [p] "+r" (p),
        );
    }
    if (rem != 0) {
        if (rem >= 4 * N) {
            a0 +%= loadAligned(vec_bytes, V, p);
            a1 +%= loadAligned(vec_bytes, V, p + N);
            a2 +%= loadAligned(vec_bytes, V, p + 2 * N);
            a3 +%= loadAligned(vec_bytes, V, p + 3 * N);
            p += 4 * N;
            rem -= 4 * N;
            if (rem == 0) return hsumVec(T, (a0 +% a1) +% (a2 +% a3));
        }
        if (rem >= 2 * N) {
            a0 +%= loadAligned(vec_bytes, V, p);
            a1 +%= loadAligned(vec_bytes, V, p + N);
            p += 2 * N;
            rem -= 2 * N;
        }
        if (rem >= N) {
            a2 +%= loadAligned(vec_bytes, V, p);
            rem -= N;
        }
        if (rem != 0) {
            a3 +%= loadV(V, ptr + len - N) & loadTailMask(vec_bytes, V, rem * elem_size);
        }
    }
    return hsumVec(T, (a0 +% a1) +% (a2 +% a3));
}
