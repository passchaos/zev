const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact = @import("compact_x86.zig");
const numeric_x86 = @import("numeric_x86.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Half = @Vector(16, u8);
const Bytes = @Vector(32, u8);
const Dwords8 = @Vector(8, i32);

pub fn supported(comptime T: type, comptime n: usize) bool {
    if (!has_sse2 or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    return vec_bytes >= 8 and vec_bytes <= 64;
}

pub fn supportsStore(comptime T: type, comptime n: usize) bool {
    if (!has_sse2 or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    if (vec_bytes > 64) return false;
    if (n == 2) return true;
    return has_ssse3 and vec_bytes >= 8;
}

inline fn keep128(comptime V: type, v: V) V {
    return asm (""
        : [out] "=x" (-> V),
        : [in] "0" (v),
    );
}

inline fn keep256(comptime V: type, v: V) V {
    return asm (""
        : [out] "=x" (-> V),
        : [in] "0" (v),
    );
}

fn ControlTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    return struct {
        // For short stores the last row is the identity and means append.
        const rows = blk: {
            @setEvalBranchQuota(20_000);
            var table: [if (vec_bytes == 32) n else n + 1]@Vector(vec_bytes, u8) align(64) = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [vec_bytes]u8 = undefined;
                for (0..n) |lane| {
                    if (lane == position) {
                        for (0..elem_size) |b| {
                            row[lane * elem_size + b] = if (vec_bytes == 32) 0xff else @intCast((n - 1) * elem_size + b);
                        }
                    } else {
                        const source = lane - @intFromBool(lane > position);
                        for (0..elem_size) |b| {
                            const byte_idx = source * elem_size + b;
                            row[lane * elem_size + b] = @intCast(if (vec_bytes == 32) (byte_idx + elem_size) % 16 else byte_idx);
                        }
                    }
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

// 16-byte PSHUFB table for 8-byte vectors (u8x8, i8x8, u16x4, i16x4, u32x2, i32x2, f32x2)
// widened into a 128-bit XMM register. Allows folding the 16B table load into vpshufb.
fn ControlTable8In16(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        const rows: [n]Half align(64) = blk: {
            @setEvalBranchQuota(20_000);
            var table: [n]Half = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [16]u8 = @splat(0x80);
                for (0..n) |lane| {
                    const source = if (lane == position) n - 1 else lane - @intFromBool(lane > position);
                    for (0..elem_size) |b| {
                        row[lane * elem_size + b] = @intCast(source * elem_size + b);
                    }
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

// Dual-purpose VPERMPS/VPERMD + VBLENDVPS control table for 32B vectors of 32/64-bit lanes on AVX2:
// bits 0..2 select the source dword in value; bit 31 is 1 at the inserted hole and 0 elsewhere.
fn DwordInsertTable32(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        const rows: [n]Dwords8 align(64) = blk: {
            var table: [n]Dwords8 = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [8]i32 = undefined;
                for (0..n) |lane| {
                    if (lane == position) {
                        if (elem_size == 4) {
                            row[lane] = -1;
                        } else {
                            row[lane * 2] = -1;
                            row[lane * 2 + 1] = -1;
                        }
                    } else {
                        const src_lane = lane - @intFromBool(lane > position);
                        if (elem_size == 4) {
                            row[lane] = @intCast(src_lane);
                        } else {
                            row[lane * 2] = @intCast(src_lane * 2);
                            row[lane * 2 + 1] = @intCast(src_lane * 2 + 1);
                        }
                    }
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

// Dual-purpose VPERMPS/VPERMD + VBLENDVPS control table for 64B vectors of 32/64-bit lanes on AVX2.
// Low half permutes `lo`; high half permutes `hi_in` where dead slot `half - 1` holds `lo[half - 1]`.
fn DwordInsertTable64(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const half = n / 2;
    return struct {
        const rows: [n][2]Dwords8 align(64) = blk: {
            @setEvalBranchQuota(20_000);
            var table: [n][2]Dwords8 = undefined;
            for (&table, 0..) |*entry, position| {
                var lo_row: [8]i32 = undefined;
                var hi_row: [8]i32 = undefined;
                for (0..half) |lane| {
                    if (lane == position) {
                        if (elem_size == 4) {
                            lo_row[lane] = -1;
                        } else {
                            lo_row[lane * 2] = -1;
                            lo_row[lane * 2 + 1] = -1;
                        }
                    } else {
                        const src_lane = lane - @intFromBool(lane > position);
                        if (elem_size == 4) {
                            lo_row[lane] = @intCast(src_lane);
                        } else {
                            lo_row[lane * 2] = @intCast(src_lane * 2);
                            lo_row[lane * 2 + 1] = @intCast(src_lane * 2 + 1);
                        }
                    }
                }
                for (0..half) |k| {
                    const lane = half + k;
                    if (lane == position) {
                        if (elem_size == 4) {
                            hi_row[k] = -1;
                        } else {
                            hi_row[k * 2] = -1;
                            hi_row[k * 2 + 1] = -1;
                        }
                    } else {
                        const src_lane = lane - @intFromBool(lane > position);
                        const idx = (src_lane -% half) & (half - 1);
                        if (elem_size == 4) {
                            hi_row[k] = @intCast(idx);
                        } else {
                            hi_row[k * 2] = @intCast(idx * 2);
                            hi_row[k * 2 + 1] = @intCast(idx * 2 + 1);
                        }
                    }
                }
                entry.* = .{ lo_row, hi_row };
            }
            break :blk table;
        };
    };
}

// Dual-half 128-bit PSHUFB table for 32B vectors on SSSE3:
// Low 16B half uses unshifted `lo`; high 16B half uses `palignr(hi, lo, 16 - elem_size)`.
fn Ssse3ControlTable32(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        const rows: [n][2]Half align(64) = blk: {
            @setEvalBranchQuota(20_000);
            var table: [n][2]Half = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [32]u8 = undefined;
                for (0..n) |lane| {
                    if (lane == position) {
                        for (0..elem_size) |b| row[lane * elem_size + b] = 0xff;
                    } else {
                        const source = lane - @intFromBool(lane > position);
                        const is_hi = (lane * elem_size) >= 16;
                        for (0..elem_size) |b| {
                            const byte_idx = source * elem_size + b;
                            row[lane * elem_size + b] = @intCast(if (is_hi) (byte_idx + elem_size) % 16 else byte_idx);
                        }
                    }
                }
                entry.* = .{ row[0..16].*, row[16..32].* };
            }
            break :blk table;
        };
    };
}

// Within each 128-bit half of a 256-bit register, take the last elem_size bytes of carry and first (16 - elem_size) bytes of input.
inline fn shiftIn(comptime elem_size: usize, carry: Bytes, input: Bytes) Bytes {
    const mask = comptime blk: {
        var m: [32]i32 = undefined;
        for (0..16) |i| {
            m[i] = if (i < elem_size) @intCast(16 - elem_size + i) else -@as(i32, @intCast(1 + i - elem_size));
            m[16 + i] = if (i < elem_size) @intCast(32 - elem_size + i) else -@as(i32, @intCast(17 + i - elem_size));
        }
        break :blk m;
    };
    return @shuffle(u8, carry, input, mask);
}

// 128-bit palignr $(16 - elem_size) for SSSE3.
inline fn shiftIn128(comptime elem_size: usize, carry: Half, input: Half) Half {
    const mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| {
            m[i] = if (i < elem_size) @intCast(16 - elem_size + i) else -@as(i32, @intCast(1 + i - elem_size));
        }
        break :blk m;
    };
    return @shuffle(u8, carry, input, mask);
}

// Pure SSE2 128-bit byte shift: uses pslldq $(elem_size) and psrldq $(16 - elem_size) + por.
inline fn shiftInSse2(comptime elem_size: usize, comptime has_carry: bool, carry: Half, input: Half) Half {
    const zero: Half = @splat(0);
    const shl_mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i < elem_size) @intCast(i) else ~@as(i32, @intCast(i - elem_size));
        break :blk m;
    };
    const shl = @shuffle(u8, zero, input, shl_mask);
    if (!has_carry) return shl;
    const shr_mask = comptime blk: {
        var m: [16]i32 = undefined;
        for (0..16) |i| m[i] = if (i < elem_size) @intCast(16 - elem_size + i) else ~@as(i32, @intCast(i));
        break :blk m;
    };
    const shr = @shuffle(u8, carry, zero, shr_mask);
    return shl | shr;
}

// Precomputed SSE2 XOR-blend masks indexed by position:
// For each 16B chunk k, pair[0] = m_lt (0xff where lane < position) and pair[1] = m_gt (0xff where lane > position).
fn Sse2BlendTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const vec_bytes = @max(16, n * elem_size);
    const num_chunks = vec_bytes / 16;
    return struct {
        const rows: [n][num_chunks][2]Half align(64) = blk: {
            @setEvalBranchQuota(40_000);
            var table: [n][num_chunks][2]Half = undefined;
            for (&table, 0..) |*entry, position| {
                var lt_bytes: [vec_bytes]u8 = @splat(0);
                var gt_bytes: [vec_bytes]u8 = @splat(0);
                for (0..n) |lane| {
                    if (lane < position) {
                        for (0..elem_size) |b| lt_bytes[lane * elem_size + b] = 0xff;
                    } else if (lane > position) {
                        for (0..elem_size) |b| gt_bytes[lane * elem_size + b] = 0xff;
                    }
                }
                var chunks: [num_chunks][2]Half = undefined;
                for (0..num_chunks) |k| {
                    chunks[k] = .{
                        lt_bytes[k * 16 ..][0..16].*,
                        gt_bytes[k * 16 ..][0..16].*,
                    };
                }
                entry.* = chunks;
            }
            break :blk table;
        };
    };
}

inline fn xorBlend128(base_v: Half, alt_v: Half, mask: Half) Half {
    const masked = keep128(Half, (base_v ^ alt_v) & mask);
    return base_v ^ masked;
}

inline fn insertSse2Chunk16(
    comptime elem_size: usize,
    comptime has_carry: bool,
    carry: Half,
    chunk: Half,
    fill: Half,
    masks: [2]Half,
) Half {
    const shifted = shiftInSse2(elem_size, has_carry, carry, chunk);
    const t = xorBlend128(fill, chunk, masks[0]);
    return xorBlend128(t, shifted, masks[1]);
}

inline fn insertSse2(comptime T: type, comptime n: usize, value: @Vector(n, T), position: usize, inserted: T) @Vector(n, T) {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    if (comptime n == 2) {
        const Bits = @Int(.unsigned, @bitSizeOf(T));
        const v0: Bits = @bitCast(value[0]);
        const ins: Bits = @bitCast(inserted);
        const out: @Vector(2, Bits) = .{
            if (position == 0) ins else v0,
            if (position == 0) v0 else ins,
        };
        return @bitCast(out);
    }
    const chunk_n = 16 / elem_size;
    const fill: Half = @bitCast(@as(@Vector(chunk_n, T), @splat(inserted)));
    const row = Sse2BlendTable(T, n).rows[position];
    if (comptime vec_bytes == 8) {
        const Wide = @Vector(2 * n, T);
        const extend = comptime blk: {
            var m: [2 * n]i32 = @splat(0);
            for (0..n) |i| m[i] = @intCast(i);
            break :blk m;
        };
        const wide: Half = @bitCast(keep128(Wide, @shuffle(T, value, undefined, extend)));
        const out_wide: Wide = @bitCast(insertSse2Chunk16(elem_size, false, undefined, wide, fill, row[0]));
        return @shuffle(T, out_wide, undefined, std.simd.iota(i32, n));
    }
    const num_chunks = vec_bytes / 16;
    const raw_chunks: [num_chunks]@Vector(chunk_n, T) = @bitCast(value);
    var chunks: [num_chunks]Half = undefined;
    inline for (0..num_chunks) |k| chunks[k] = @bitCast(keep128(@Vector(chunk_n, T), raw_chunks[k]));
    var out: [num_chunks]Half = undefined;
    inline for (0..num_chunks) |k| {
        const carry: Half = if (k == 0) undefined else chunks[k - 1];
        out[k] = insertSse2Chunk16(elem_size, k != 0, carry, chunks[k], fill, row[k]);
    }
    return @bitCast(out);
}

pub inline fn insert(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;

    if (comptime !has_ssse3) {
        return insertSse2(T, n, value, position, inserted);
    }

    if (comptime vec_bytes == 8) {
        const Wide = @Vector(2 * n, T);
        const extend = comptime blk: {
            var m: [2 * n]i32 = @splat(0);
            for (0..n) |i| m[i] = @intCast(i);
            break :blk m;
        };
        var wide = keep128(Wide, @shuffle(T, value, undefined, extend));
        wide[n - 1] = inserted;
        const shuf: Wide = @bitCast(avx2.shuffleBytes128(@bitCast(wide), ControlTable8In16(T, n).rows[position]));
        return @shuffle(T, shuf, undefined, std.simd.iota(i32, n));
    }

    if (comptime vec_bytes == 16) {
        var input = keep128(@Vector(n, T), value);
        input[n - 1] = inserted;
        return @bitCast(avx2.shuffleBytes128(@bitCast(input), ControlTable(T, n).rows[position]));
    }

    if (comptime vec_bytes == 32) {
        if (comptime has_avx2 and elem_size >= 4) {
            const ctrl = DwordInsertTable32(T, n).rows[position];
            const shifted = avx2.permuteDwords(@bitCast(value), ctrl);
            const fill: @Vector(8, f32) = @bitCast(@as(@Vector(n, T), @splat(inserted)));
            return @bitCast(numeric_x86.blendvPs256(@bitCast(shifted), fill, @bitCast(ctrl)));
        }
        if (comptime has_avx2) {
            const input = keep256(@Vector(n, T), value);
            const input_bytes: Bytes = @bitCast(input);
            const low = std.simd.extract(input_bytes, 0, 16);
            const windows = shiftIn(elem_size, keep256(Bytes, std.simd.join(low, low)), input_bytes);
            const control = ControlTable(T, n).rows[position];
            if (comptime elem_size == 1) {
                const byte: u8 = @bitCast(inserted);
                if (@extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte) and byte <= 240) {
                    const at_position = control -| @as(Bytes, @splat(~byte));
                    return @bitCast(avx2.shuffleBytes(windows, control) | at_position);
                }
            }
            const fill: Bytes = @bitCast(@as(@Vector(n, T), @splat(inserted)));
            return @bitCast(avx2.shuffleBytes(windows ^ fill, control) ^ fill);
        }
        const half = n / 2;
        const lo: Half = @bitCast(keep128(@Vector(half, T), std.simd.extract(value, 0, half)));
        const hi: Half = @bitCast(keep128(@Vector(half, T), std.simd.extract(value, half, half)));
        const w_hi = shiftIn128(elem_size, lo, hi);
        const ctrl = Ssse3ControlTable32(T, n).rows[position];
        const fill: Half = @bitCast(@as(@Vector(half, T), @splat(inserted)));
        const out_lo = avx2.shuffleBytes128(lo ^ fill, ctrl[0]) ^ fill;
        const out_hi = avx2.shuffleBytes128(w_hi ^ fill, ctrl[1]) ^ fill;
        return @bitCast(std.simd.join(out_lo, out_hi));
    }

    // vec_bytes == 64
    const half = n / 2;
    if (comptime has_avx2 and elem_size >= 4) {
        const lo: Dwords8 = @bitCast(keep256(@Vector(half, T), std.simd.extract(value, 0, half)));
        const hi: Dwords8 = @bitCast(keep256(@Vector(half, T), std.simd.extract(value, half, half)));
        const hi_in: Dwords8 = if (elem_size == 4)
            @shuffle(i32, hi, lo, [8]i32{ 0, 1, 2, 3, 4, 5, 6, ~@as(i32, 7) })
        else
            @shuffle(i32, hi, lo, [8]i32{ 0, 1, 2, 3, 4, 5, ~@as(i32, 6), ~@as(i32, 7) });
        const ctrl = DwordInsertTable64(T, n).rows[position];
        const s_lo = avx2.permuteDwords(lo, ctrl[0]);
        const s_hi = avx2.permuteDwords(hi_in, ctrl[1]);
        const fill: @Vector(8, f32) = @bitCast(@as(@Vector(half, T), @splat(inserted)));
        const out_lo = numeric_x86.blendvPs256(@bitCast(s_lo), fill, @bitCast(ctrl[0]));
        const out_hi = numeric_x86.blendvPs256(@bitCast(s_hi), fill, @bitCast(ctrl[1]));
        return @bitCast([2]@Vector(8, f32){ out_lo, out_hi });
    }
    const lo = std.simd.extract(value, 0, half);
    const hi = std.simd.extract(value, half, half);
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const carry_bits: Bits = @bitCast(lo[half - 1]);
    const ins_bits: Bits = @bitCast(inserted);
    const pos: usize = position;
    const in_lo = pos < half;
    const lo_pos: std.math.IntFittingRange(0, half - 1) = @intCast(@min(pos, half - 1));
    const hi_pos: std.math.IntFittingRange(0, half - 1) = @intCast(pos -| half);
    const lo_ins: T = @bitCast(if (in_lo) ins_bits else carry_bits);
    const hi_ins: T = @bitCast(if (in_lo) carry_bits else ins_bits);
    return std.simd.join(
        insert(T, half, lo, lo_pos, lo_ins),
        insert(T, half, hi, hi_pos, hi_ins),
    );
}

// Byte permutation table for 8-byte and 16-byte vectors on SSSE3/AVX2:
// Store 1 writes `out[0..n] = value`; Store 2 writes `out[1..n+1] = pshufb(value, rows[position])`.
fn ShortStoreTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    return struct {
        const rows: [n + 1]@Vector(vec_bytes, u8) align(64) = blk: {
            @setEvalBranchQuota(20_000);
            var table: [n + 1]@Vector(vec_bytes, u8) = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [vec_bytes]u8 = undefined;
                for (0..n) |j| {
                    const src_lane: usize = if (j >= position) j else @min(j + 1, n - 1);
                    for (0..elem_size) |b| {
                        row[j * elem_size + b] = @intCast(src_lane * elem_size + b);
                    }
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

// Half-local PSHUFB table for u8x32 storeBytes.
fn HalfStoreTable32U8() type {
    return struct {
        const rows: [33]Bytes align(64) = blk: {
            @setEvalBranchQuota(20_000);
            var table: [33]Bytes = undefined;
            for (&table, 0..) |*entry, position| {
                const offset = @intFromBool(position < 16);
                var row: [32]u8 = undefined;
                for (&row, 0..) |*slot, lane| {
                    const output = lane + offset;
                    slot.* = if (output == position) 0xff else @intCast((output - @intFromBool(output > position)) % 16);
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

// In-lane PSHUFB table for `out[1..n+1]` on 32-byte vectors of 8/16-bit lanes.
// All lanes except `j = n/2 - 1` stay within their 128-bit half; `out[n/2]` is patched by cmov.
fn FullStoreTable32(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        const rows: [n + 1]Bytes align(64) = blk: {
            @setEvalBranchQuota(20_000);
            var table: [n + 1]Bytes = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [32]u8 = undefined;
                for (0..n) |j| {
                    const half_end = if (j < n / 2) n / 2 - 1 else n - 1;
                    const src_lane: usize = if (j >= position) j else @min(j + 1, half_end);
                    for (0..elem_size) |b| {
                        row[j * elem_size + b] = @intCast((src_lane * elem_size + b) % 16);
                    }
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

// Cross-lane dword permutation table for 32-byte vectors of 32/64-bit elements on AVX2:
// Store 1 writes `out[0..n] = value`; Store 2 writes `out[1..n+1] = vpermd(value, rows[position])`.
fn DwordStoreTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        const rows: [n + 1]Dwords8 align(64) = blk: {
            var table: [n + 1]Dwords8 = undefined;
            for (&table, 0..) |*entry, position| {
                var row: [8]i32 = undefined;
                for (0..n) |j| {
                    const src_lane: usize = if (j >= position) j else @min(j + 1, n - 1);
                    if (elem_size == 4) {
                        row[j] = @intCast(src_lane);
                    } else {
                        row[j * 2] = @intCast(src_lane * 2);
                        row[j * 2 + 1] = @intCast(src_lane * 2 + 1);
                    }
                }
                entry.* = row;
            }
            break :blk table;
        };
    };
}

inline fn shuffleBytes32(value: Bytes, control: Bytes) Bytes {
    if (comptime has_avx2) return avx2.shuffleBytes(value, control);
    return std.simd.join(
        avx2.shuffleBytes128(std.simd.extract(value, 0, 16), std.simd.extract(control, 0, 16)),
        avx2.shuffleBytes128(std.simd.extract(value, 16, 16), std.simd.extract(control, 16, 16)),
    );
}

inline fn storeBytes(comptime n: usize, out: *[n + 1]u8, input: @Vector(n, u8), position: usize, byte: u8) void {
    if (n <= 16) {
        // If the caller selects either end, the whole block stays contiguous.
        // Query the proof at compile time so arbitrary positions pay no branch.
        const endpoint = (position & (n - 1)) == 0;
        if (@extern(*const fn (bool) callconv(.c) bool, .{ .name = "llvm.is.constant.i1" })(endpoint) and endpoint) {
            const start: usize = @intFromBool(position == 0);
            out[start..][0..n].* = input;
            out[position] = byte;
            return;
        }
        out[1..][0..n].* = input;
        out[0..n].* = compact.shuffleBytes(n, input, ControlTable(u8, n).rows[position]);
        out[position] = byte;
        return;
    }
    if (comptime !has_avx2) {
        const offset: usize = @intFromBool(position < 16);
        out[1 - offset ..][0..32].* = input;
        out[offset..][0..32].* = shuffleBytes32(input, HalfStoreTable32U8().rows[position]);
        out[position] = byte;
        return;
    }
    const at_end = position == n;
    if (@extern(*const fn (bool) callconv(.c) bool, .{ .name = "llvm.is.constant.i1" })(at_end) and at_end) {
        out[0..n].* = input;
        out[n] = byte;
        return;
    }
    const literal = @extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte);
    if (literal and position == 0) {
        out[0] = byte;
        out[1..33].* = input;
        return;
    }
    if (literal and byte != 0) {
        if (position == n) {
            out[0..n].* = input;
            out[n] = byte;
            return;
        }
        out[1..33].* = input;
        const lo = std.simd.extract(input, 0, 16);
        if (position < 16) {
            out[0..16].* = insert(u8, 16, lo, @intCast(position), byte);
        } else {
            out[0..16].* = lo;
            const hi = std.simd.extract(input, 16, 16);
            out[16..32].* = insert(u8, 16, hi, @intCast(position - 16), byte);
        }
        return;
    }
    const offset: usize = @intFromBool(position < 16);
    out[1 - offset ..][0..32].* = input;
    out[offset..][0..32].* = compact.shuffleBytes(32, input, HalfStoreTable32U8().rows[position]);
    if (!literal or position == n) out[position] = byte;
}

pub inline fn store(comptime T: type, comptime n: usize, out: *[n + 1]T, value: @Vector(n, T), position: usize, inserted: T) void {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;

    // 2-lane vectors (any element type, any SSE2+ target): 3 non-overlapping scalar stores + 1 hole store.
    if (comptime n == 2) {
        const v0 = value[0];
        const v1 = value[1];
        out[0] = v0;
        out[1] = if (position < 2) v0 else v1;
        out[2] = v1;
        out[position] = inserted;
        return;
    }

    // 64-byte vectors: write the unaffected 32B half and delegate the active 32B half.
    if (comptime vec_bytes == 64) {
        const half = n / 2;
        const lo = std.simd.extract(value, 0, half);
        const hi = std.simd.extract(value, half, half);
        if (position < half) {
            out[half + 1 ..][0..half].* = hi;
            store(T, half, out[0 .. half + 1], lo, position, inserted);
        } else {
            out[0..half].* = lo;
            store(T, half, out[half .. n + 1], hi, position - half, inserted);
        }
        return;
    }

    if (comptime (T == u8 or T == i8)) {
        storeBytes(n, @ptrCast(out), @bitCast(value), position, @bitCast(inserted));
        return;
    }

    // 8-byte and 16-byte vectors on SSSE3/AVX2 (u16x4, i16x4, u16x8, i16x8, u32x4, i32x4, f32x4):
    // Store 1 at out[0..n], Store 2 at out[1..n+1] via PSHUFB, Store 3 at out[position].
    if (comptime vec_bytes <= 16) {
        out[0..n].* = value;
        out[1..][0..n].* = @bitCast(compact.shuffleBytes(vec_bytes, @bitCast(value), ShortStoreTable(T, n).rows[position]));
        out[position] = inserted;
        return;
    }

    // 32-byte vectors of 32/64-bit elements on AVX2 (u32x8, i32x8, f32x8, u64x4, i64x4, f64x4):
    // Store 1 at out[0..n], Store 2 at out[1..n+1] via VPERMD, Store 3 at out[position].
    if (comptime has_avx2 and elem_size >= 4) {
        out[0..n].* = value;
        out[1..][0..n].* = @bitCast(avx2.permuteDwords(@bitCast(value), DwordStoreTable(T, n).rows[position]));
        out[position] = inserted;
        return;
    }

    // 32-byte vectors of 16-bit elements on AVX2 (u16x16, i16x16) and 32-byte vectors on SSSE3:
    // Fixed-offset in-lane PSHUFB at out[1..n+1] plus scalar patch at the 128-bit boundary out[n/2].
    const mid: T = if (position > n / 2) value[n / 2] else value[n / 2 - 1];
    out[0] = value[0];
    out[1..][0..n].* = @bitCast(shuffleBytes32(@bitCast(value), FullStoreTable32(T, n).rows[position]));
    out[n / 2] = mid;
    out[position] = inserted;
}
