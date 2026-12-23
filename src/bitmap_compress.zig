const std = @import("std");
const bitmaps = @import("bitmap_window.zig");
const blocks = @import("block.zig");
const memory = @import("memory.zig");
const x86 = @import("ops/compact_wide_x86.zig");

/// Copies the elements selected by src.len LSB-first bits starting at bit_offset.
/// Preserves source order and returns the number of elements written. Only that
/// prefix of dst is modified. The prefix may begin at src.ptr or be disjoint
/// from src, and must be disjoint from the bitmap bytes in use. All source
/// elements must be initialized and readable, including unselected elements.
/// All errors leave dst unchanged. An empty src succeeds without reading bitmap.
pub fn compressBitmapInto(
    comptime T: type,
    src: []const T,
    bitmap: []const u8,
    bit_offset: usize,
    dst: []T,
) error{ BitmapOutOfBounds, InsufficientCapacity, Overlap }!usize {
    blocks.requireElement(T);
    if (src.len == 0) return 0;
    const window = try bitmaps.Window.checked(bitmap, bit_offset, src.len);
    const count = window.population();
    if (count > dst.len) return error.InsufficientCapacity;
    if (count == 0) return 0;
    const written = dst[0..count];
    const in_place = src.ptr == written.ptr;
    if ((!in_place and !memory.disjoint(T, src, written)) or
        !memory.disjoint(u8, window.bytes, std.mem.sliceAsBytes(written))) return error.Overlap;

    if (count == src.len) {
        if (!in_place) @memcpy(written, src);
    } else {
        compressForward(T, src, window, written, in_place);
    }
    return count;
}

inline fn copySelected(comptime T: type, src: []const T, dst: []T, output: *usize, mask: u8) void {
    var bits = mask;
    while (bits != 0) {
        const lane = @ctz(bits);
        bits &= bits - 1;
        dst[output.*] = src[lane];
        output.* += 1;
    }
}

fn compressForward(comptime T: type, src: []const T, window: bitmaps.Window, dst: []T, in_place: bool) void {
    const bitmap = window.bytes;
    const start: usize = window.start;
    var input: usize = 0;
    var output: usize = 0;
    if (start != 0) {
        input = @min(src.len, 8 - start);
        const mask = if (input == 8 - start) bitmap[0] else bitmap[0] & window.tailMask();
        copySelected(T, src, dst, &output, mask >> window.start);
    }

    if (!@inComptime() and comptime x86.supported(T)) {
        const D = blocks.Block(T, .{ .fixed = 32 / @sizeOf(T) });
        const Bits = @Int(.unsigned, D.N);
        const end = (start + src.len) / 8;
        while (src.len - input >= 32 and dst.len - output >= 32) {
            const index = (start + input) / 8;
            const bits = std.mem.readInt(u32, bitmap[index..][0..4], .little);
            if (bits == 0 or bits == 0xffffffff) {
                const len = (uniformEnd(bitmap, index + 4, end, @truncate(bits)) - index) * 8;
                if (bits != 0) {
                    if (!in_place or output != input)
                        @memmove(dst[output..][0..len], src[input..][0..len]);
                    output += len;
                }
                input += len;
            } else {
                // The entire group fits inside the final written prefix.
                // output <= input at each block, so loading before storing
                // also keeps all unread input intact for in-place calls.
                inline for (0..32 / D.N) |i| {
                    const mask: Bits = @truncate(bits >> (i * D.N));
                    const values = D.load(src[input + i * D.N ..][0..D.N]);
                    D.store(dst[output..][0..D.N], x86.pack(T, values, mask));
                    output += @popCount(mask);
                }
                input += 32;
            }
        }
    }

    while (src.len - input >= 8 and output != dst.len) : (input += 8)
        copySelected(T, src[input..], dst, &output, bitmap[(start + input) / 8]);
    if (output != dst.len)
        copySelected(T, src[input..], dst, &output, bitmap[(start + input) / 8] & window.tailMask());
}

fn uniformEnd(bitmap: []const u8, first: usize, end: usize, byte: u8) usize {
    const word = @as(u64, byte) * 0x0101_0101_0101_0101;
    var next = first;
    while (end - next >= 8 and std.mem.readInt(u64, bitmap[next..][0..8], .little) == word)
        next += 8;
    if (next != first) {
        while (next < end and bitmap[next] == byte) next += 1;
    }
    return next;
}
