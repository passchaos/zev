const std = @import("std");
const builtin = @import("builtin");
const avx2 = @import("../intrinsics/x86_avx2.zig");
const compact = @import("compact_x86.zig");

const is_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const has_sse2 = is_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
const has_ssse3 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const has_avx2 = has_sse2 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

const Half = @Vector(16, u8);
const Bytes = @Vector(32, u8);
const Dwords8 = @Vector(8, i32);

pub fn supported(comptime T: type, comptime n: usize) bool {
    if (!is_x86) return false;
    if (T == u8 or T == i8) {
        return switch (n) {
            8, 16 => has_ssse3,
            32 => has_avx2,
            else => false,
        };
    }
    const vec_bytes = n * @sizeOf(T);
    return has_ssse3 and n >= 4 and (vec_bytes == 8 or vec_bytes == 16);
}

pub fn supportsStore(comptime T: type, comptime n: usize) bool {
    if (!has_sse2 or n < 2) return false;
    const vec_bytes = n * @sizeOf(T);
    if (vec_bytes > 64) return false;
    if (n == 2) return true;
    return has_ssse3 and vec_bytes >= 8;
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

// Within each 128-bit half, take the carry byte and the first 15 input bytes.
inline fn shiftIn(carry: Bytes, input: Bytes) Bytes {
    return @shuffle(u8, carry, input, [32]i32{
        15, -1,  -2,  -3,  -4,  -5,  -6,  -7,  -8,  -9,  -10, -11, -12, -13, -14, -15,
        31, -17, -18, -19, -20, -21, -22, -23, -24, -25, -26, -27, -28, -29, -30, -31,
    });
}

pub inline fn insert(comptime T: type, comptime n: usize, value: @Vector(n, T), position: std.math.IntFittingRange(0, n - 1), inserted: T) @Vector(n, T) {
    const elem_size = @sizeOf(T);
    const vec_bytes = n * elem_size;
    // The last input lane is dead. Keep the full register so LLVM does not
    // split a caller's unaligned block load into several small loads.
    var input: @Vector(n, T) = if (vec_bytes == 8) value else asm (""
        : [out] "=x" (-> @Vector(n, T)),
        : [in] "0" (value),
    );
    if (comptime vec_bytes <= 16) {
        input[n - 1] = inserted;
        return @bitCast(compact.shuffleBytes(vec_bytes, @bitCast(input), ControlTable(T, n).rows[position]));
    }

    const byte: u8 = @bitCast(inserted);
    const input_bytes: Bytes = @bitCast(input);
    const low = std.simd.extract(input_bytes, 0, 16);
    if (position == 0)
        return @bitCast(shiftIn(std.simd.join(@as(Half, @splat(byte)), low), input_bytes));

    // Byte 15 starts both windows. Every source byte for an output lane
    // is now in its own half, including the carry into output lane 16.
    const windows = shiftIn(std.simd.join(low, low), input_bytes);
    const control = ControlTable(u8, 32).rows[position];
    if (@extern(*const fn (u8) callconv(.c) bool, .{ .name = "llvm.is.constant.i8" })(byte) and byte <= 240) {
        // Valid indices are 0..15 and the hole is 255. Saturating subtraction
        // yields zero for every index and exactly the literal byte at the hole.
        const at_position = control -| @as(Bytes, @splat(~byte));
        return @bitCast(compact.shuffleBytes(32, windows, control) | at_position);
    }
    const fill: Bytes = @splat(byte);
    return @bitCast(compact.shuffleBytes(32, windows ^ fill, control) ^ fill);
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
