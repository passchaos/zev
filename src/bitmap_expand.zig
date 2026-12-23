const std = @import("std");
const blocks = @import("block.zig");
const memory = @import("memory.zig");
const x86 = @import("ops/expand_x86.zig");

/// Expands src into dst using the dst.len bits starting at bit_offset.
/// Bits are LSB-first. Each set bit consumes one value in order, and each
/// clear bit writes fill. src.len must match the number of set bits.
/// src may be the exact prefix of dst or disjoint. Bitmap bytes in use
/// must be disjoint from dst. All errors leave dst unchanged.
/// Empty src and dst succeed without reading bitmap at any bit offset.
pub fn expandBitmapInto(
    comptime T: type,
    src: []const T,
    bitmap: []const u8,
    bit_offset: usize,
    dst: []T,
    fill: T,
) error{ BitmapOutOfBounds, LengthMismatch, Overlap }!void {
    blocks.requireElement(T);
    if (dst.len == 0) {
        if (src.len != 0) return error.LengthMismatch;
        return;
    }
    const end = std.math.add(usize, bit_offset, dst.len) catch return error.BitmapOutOfBounds;
    const limit = end / 8 + @intFromBool(end % 8 != 0);
    if (limit > bitmap.len) return error.BitmapOutOfBounds;

    const window = bitmap[bit_offset / 8 .. limit];
    const start: u3 = @truncate(bit_offset);
    if (!matchesPopulation(window, start, @truncate(end), src.len, dst.len)) return error.LengthMismatch;
    const in_place = src.ptr == dst.ptr;
    if ((!in_place and !memory.disjoint(T, src, dst)) or
        !memory.disjoint(u8, window, std.mem.sliceAsBytes(dst))) return error.Overlap;
    if (src.len == 0) {
        @memset(dst, fill);
        return;
    }
    if (src.len == dst.len) {
        if (!in_place) @memcpy(dst, src);
        return;
    }
    expandBackward(T, src, window, start, dst, fill, in_place);
}

fn matchesPopulation(bitmap: []const u8, start: u3, end: u3, expected: usize, len: usize) bool {
    const head = @as(u8, 0xff) << start;
    const tail = if (end == 0) 0xff else (@as(u8, 1) << end) - 1;
    if (bitmap.len == 1) return @popCount(bitmap[0] & head & tail) == expected;
    const last = bitmap.len - 1;
    const first_bits = bitmap[0] & head;
    const last_bits = bitmap[last] & tail;
    if (expected == 0)
        return (first_bits | last_bits) == 0 and uniformStart(bitmap, 1, last, 0) == 1;
    if (expected == len)
        return first_bits == head and last_bits == tail and uniformStart(bitmap, 1, last, 0xff) == 1;
    var count: usize = @as(usize, @popCount(first_bits)) + @popCount(last_bits);
    const interior = bitmap[1..last];
    if (interior.len >= 8) {
        // The final word may overlap an earlier load. Shift out the already
        // counted bytes so every bit contributes exactly once.
        const prefix = std.mem.alignBackward(usize, interior.len - 1, 8);
        var index: usize = 0;
        while (index < prefix) : (index += 8)
            count += @popCount(std.mem.readInt(u64, interior[index..][0..8], .little));
        const tail_word = std.mem.readInt(u64, interior[interior.len - 8 ..][0..8], .little);
        const shift: u6 = @intCast((8 - (interior.len - prefix)) * 8);
        count += @popCount(tail_word >> shift);
    } else {
        for (interior) |bits| count += @popCount(bits);
    }
    return count == expected;
}

/// Find the start of a uniform byte run ending at end, within [lower, end).
fn uniformStart(bitmap: []const u8, lower: usize, end: usize, byte: u8) usize {
    const word = @as(u64, byte) * 0x0101_0101_0101_0101;
    var first = end;
    while (first - lower >= 8 and std.mem.readInt(u64, bitmap[first - 8 ..][0..8], .little) == word)
        first -= 8;
    while (first > lower and bitmap[first - 1] == byte) first -= 1;
    return first;
}

inline fn takeLane(comptime T: type, src: []const T, input: *usize, bitmap: []const u8, bit: usize, fill: T) T {
    if (bitmap[bit / 8] & (@as(u8, 1) << @as(u3, @truncate(bit))) == 0) return fill;
    input.* -= 1;
    return src[input.*];
}

inline fn writeUniform(comptime T: type, src: []const T, dst: []T, input: *usize, output: *usize, len: usize, is_null: bool, fill: T) void {
    output.* -= len;
    if (is_null) {
        @memset(dst[output.*..][0..len], fill);
    } else {
        input.* -= len;
        @memmove(dst[output.*..][0..len], src[input.*..][0..len]);
    }
}

fn expandBackward(comptime T: type, src: []const T, bitmap: []const u8, start: usize, dst: []T, fill: T, in_place: bool) void {
    const D = blocks.Block(T, .{ .fixed = 8 });
    var input = src.len;
    var output = dst.len;
    while (output != 0 and (start + output) % 8 != 0) {
        output -= 1;
        dst[output] = takeLane(T, src, &input, bitmap, start + output, fill);
    }

    if (!@inComptime() and comptime @sizeOf(T) == 4 and x86.supported(T, 8)) {
        while (output >= 32 and input >= 32 and input != output) {
            const end = (start + output) / 8;
            const bits = std.mem.readInt(u32, bitmap[end - 4 ..][0..4], .little);
            if (bits == 0 or bits == 0xffffffff) {
                const lower = end - output / 8;
                const is_null = bits == 0;
                const pattern: u64 = if (is_null) 0 else std.math.maxInt(u64);
                // Handle a short uniform group with a fixed-size operation.
                // A longer run amortizes the scan and variable-size copy.
                if (end - lower >= 12 and std.mem.readInt(u64, bitmap[end - 12 ..][0..8], .little) == pattern) {
                    const first = uniformStart(bitmap, lower, end - 12, @truncate(bits));
                    writeUniform(T, src, dst, &input, &output, (end - first) * 8, is_null, fill);
                } else {
                    writeUniform(T, src, dst, &input, &output, 32, is_null, fill);
                }
            } else {
                // A group begins with at least 32 packed values. Each
                // window ends at the old cursor and stays inside the source.
                inline for (0..4) |i| {
                    output -= 8;
                    const byte: u8 = @truncate(bits >> ((3 - i) * 8));
                    const values = D.load(src[input - 8 ..][0..8]);
                    input -= @popCount(byte);
                    D.store(dst[output..], x86.expandSuffixDwords(T, values, byte, fill));
                }
            }
        }
    }

    while (output >= 8 and input != 0 and input != output) {
        output -= 8;
        const bits = bitmap[(start + output) / 8];
        const count: usize = @popCount(bits);
        input -= count;
        D.store(dst[output..], D.expandLoad(src[input..][0..count], D.Mask.fromBits(bits), fill));
    }
    while (output != 0 and input != 0 and input != output) {
        output -= 1;
        dst[output] = takeLane(T, src, &input, bitmap, start + output, fill);
    }

    // The checked population leaves either an all-null or an all-valid prefix.
    if (input == 0) {
        @memset(dst[0..output], fill);
    } else if (!in_place) {
        @memcpy(dst[0..output], src[0..input]);
    }
}
