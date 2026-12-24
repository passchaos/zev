//! 32-bit AVX2 bulk backward bitmap expansion: aligns backward 256-bit stores
//! to 32-byte boundaries so stores never split 64-byte cache lines, then pairs
//! in-bounds software prefetch with byte-aligned or shifted bitmap loads.
const std = @import("std");
const blocks = @import("block.zig");
const x86 = @import("ops/expand_x86.zig");
const common = @import("bitmap_expand.zig");

inline fn expandDwordMixed(
    comptime T: type,
    src: []const T,
    dst: []T,
    input: *usize,
    output: *usize,
    bits: u32,
    fill: T,
    comptime prefetch: bool,
) void {
    const D = blocks.Block(T, .{ .fixed = 8 });
    if (prefetch) {
        // Two destination lines (128 bytes) and one source line behind the
        // backward cursors stay strictly inside dst and src (guarded by >= 160).
        @prefetch(dst.ptr + output.* - 144, .{ .rw = .write, .locality = 3, .cache = .data });
        @prefetch(dst.ptr + output.* - 160, .{ .rw = .write, .locality = 3, .cache = .data });
        @prefetch(src.ptr + input.* - 144, .{ .rw = .read, .locality = 3, .cache = .data });
    }
    // A group begins with at least 32 packed values. Each
    // window ends at the old cursor and stays inside the source.
    inline for (0..4) |i| {
        output.* -= 8;
        const mask: u8 = @truncate(bits >> (24 - i * 8));
        const values = D.load(src[input.* - 8 ..][0..8]);
        input.* -= @popCount(mask);
        D.store(dst[output.*..], x86.expandSuffix(T, 8, values, mask, fill));
    }
}

inline fn expandDwordsRem0(
    comptime T: type,
    src: []const T,
    dst: []T,
    bitmap: []const u8,
    start: usize,
    input: *usize,
    output: *usize,
    fill: T,
    comptime prefetch: bool,
) void {
    const min_elems: usize = if (prefetch) 160 else 32;
    while (output.* >= min_elems and input.* >= min_elems and input.* != output.*) {
        const end = (start + output.*) / 8;
        const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
        if (bits == 0 or bits == 0xffffffff) {
            const lower = end - output.* / 8;
            const is_null = bits == 0;
            const pattern: u64 = if (is_null) 0 else std.math.maxInt(u64);
            // Handle a short uniform group with a fixed-size operation.
            // A longer run amortizes the scan and variable-size copy.
            if (end - lower >= 12 and std.mem.readInt(u64, bitmap[end - 12 ..][0..8], .little) == pattern) {
                const first = common.uniformStart(bitmap, lower, end - 12, @truncate(bits));
                common.writeUniform(T, src, dst, input, output, (end - first) * 8, is_null, fill);
            } else {
                common.writeUniform(T, src, dst, input, output, 32, is_null, fill);
            }
        } else {
            expandDwordMixed(T, src, dst, input, output, bits, fill, prefetch);
        }
    }
}

inline fn expandDwordsRemUnaligned(
    comptime T: type,
    src: []const T,
    dst: []T,
    bitmap: []const u8,
    start: usize,
    rem: u3,
    input: *usize,
    output: *usize,
    fill: T,
    comptime prefetch: bool,
) void {
    const min_elems: usize = if (prefetch) 160 else 32;
    while (output.* >= min_elems and input.* >= min_elems and input.* != output.*) {
        const byte_start = (start + output.* - 32) / 8;
        const bits: u32 = @truncate(std.mem.readInt(u64, bitmap[byte_start..][0..8], .little) >> rem);
        if (bits == 0 or bits == 0xffffffff) {
            const is_null = bits == 0;
            const byte_pat: u8 = @truncate(bits);
            const pattern = @as(u64, byte_pat) * 0x0101_0101_0101_0101;
            const lower = byte_start - (output.* - 32) / 8;
            if (bitmap[byte_start] == byte_pat and byte_start - lower >= 8 and
                std.mem.readInt(u64, bitmap[byte_start - 8 ..][0..8], .little) == pattern)
            {
                const first = common.uniformStart(bitmap, lower, byte_start - 8, byte_pat);
                // Advancing by a multiple of 8 preserves both 32-byte dst alignment and rem.
                common.writeUniform(T, src, dst, input, output, 32 + (byte_start - first) * 8, is_null, fill);
            } else {
                common.writeUniform(T, src, dst, input, output, 32, is_null, fill);
            }
        } else {
            expandDwordMixed(T, src, dst, input, output, bits, fill, prefetch);
        }
    }
}

pub inline fn expandBulk(
    comptime T: type,
    src: []const T,
    bitmap: []const u8,
    start: usize,
    dst: []T,
    input: *usize,
    output: *usize,
    fill: T,
) void {
    // Align dst stores to 32 bytes so 256-bit stores never split 64-byte cache lines.
    const base_dwords = @intFromPtr(dst.ptr) / 4;
    while (output.* != 0 and input.* != 0 and input.* != output.* and (base_dwords + output.*) % 8 != 0) {
        output.* -= 1;
        dst[output.*] = common.takeLane(T, src, input, bitmap, start + output.*, fill);
    }
    const rem: u3 = @truncate(start + output.*);
    if (rem == 0) {
        expandDwordsRem0(T, src, dst, bitmap, start, input, output, fill, true);
        expandDwordsRem0(T, src, dst, bitmap, start, input, output, fill, false);
    } else {
        // Peel at most one group near the end of bitmap so 8-byte shifted loads stay in bounds.
        while (output.* >= 32 and input.* >= 32 and input.* != output.* and ((start + output.* - 32) / 8) + 8 > bitmap.len) {
            const byte_start = (start + output.* - 32) / 8;
            const lo: u64 = std.mem.readInt(u32, bitmap[byte_start..][0..4], .little);
            const hi: u64 = bitmap[byte_start + 4];
            const bits: u32 = @truncate((lo | (hi << 32)) >> rem);
            expandDwordMixed(T, src, dst, input, output, bits, fill, false);
        }
        expandDwordsRemUnaligned(T, src, dst, bitmap, start, rem, input, output, fill, true);
        expandDwordsRemUnaligned(T, src, dst, bitmap, start, rem, input, output, fill, false);
    }
    // Re-align to a bitmap byte boundary before the 8-lane SIMD tail.
    while (output.* != 0 and input.* != 0 and input.* != output.* and (start + output.*) % 8 != 0) {
        output.* -= 1;
        dst[output.*] = common.takeLane(T, src, input, bitmap, start + output.*, fill);
    }
}
