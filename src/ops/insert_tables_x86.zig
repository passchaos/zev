//! Comptime permutation and SSE2 XOR-blend LUTs for x86-64 insertAndShiftRight and storeWithInsert.
const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
pub const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
pub const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
pub const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

pub const Half = @Vector(16, u8);
pub const Bytes = @Vector(32, u8);
pub const Dwords8 = @Vector(8, i32);

pub inline fn keep128(comptime V: type, v: V) V {
    return asm (""
        : [out] "=x" (-> V),
        : [in] "0" (v),
    );
}

pub inline fn keep256(comptime V: type, v: V) V {
    return asm (""
        : [out] "=x" (-> V),
        : [in] "0" (v),
    );
}

pub inline fn insert16Ssse3(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    var input = keep128(@Vector(n, T), value);
    input[n - 1] = inserted;
    return @bitCast(avx2.shuffleBytes128(@bitCast(input), ControlTable(T, n).rows[position]));
}

pub fn ControlTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    return struct {
        // For short stores the last row is the identity and means append.
        pub const rows = blk: {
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
pub fn ControlTable8In16(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        pub const rows: [n]Half align(64) = blk: {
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
pub fn DwordInsertTable32(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        pub const rows: [n]Dwords8 align(64) = blk: {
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
pub fn DwordInsertTable64(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const half = n / 2;
    return struct {
        pub const rows: [n][2]Dwords8 align(64) = blk: {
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
pub fn Ssse3ControlTable32(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        pub const rows: [n][2]Half align(64) = blk: {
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

// Precomputed SSE2 XOR-blend masks indexed by position:
// For each 16B chunk k, pair[0] = m_lt (0xff where lane < position) and pair[1] = m_gt (0xff where lane > position).
pub fn Sse2BlendTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const vec_bytes = @max(16, n * elem_size);
    const num_chunks = vec_bytes / 16;
    return struct {
        pub const rows: [n][num_chunks][2]Half align(64) = blk: {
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

// Byte permutation table for 8-byte and 16-byte vectors on SSSE3/AVX2:
// Store 1 writes `out[0..n] = value`; Store 2 writes `out[1..n+1] = pshufb(value, rows[position])`.
pub fn ShortStoreTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    return struct {
        pub const rows: [n + 1]@Vector(vec_bytes, u8) align(64) = blk: {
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
pub fn HalfStoreTable32U8() type {
    return struct {
        pub const rows: [33]Bytes align(64) = blk: {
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
pub fn FullStoreTable32(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        pub const rows: [n + 1]Bytes align(64) = blk: {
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
pub fn DwordStoreTable(comptime T: type, comptime n: usize) type {
    const elem_size = @sizeOf(T);
    return struct {
        pub const rows: [n + 1]Dwords8 align(64) = blk: {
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
