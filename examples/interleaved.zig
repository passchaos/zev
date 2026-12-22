const std = @import("std");
const z = @import("zev");

fn disjoint(comptime T: type, a: []const T, b: []const T) bool {
    if (a.len == 0 or b.len == 0) return true;
    const ap = @intFromPtr(a.ptr);
    const bp = @intFromPtr(b.ptr);
    return if (ap <= bp) bp - ap >= a.len * @sizeOf(T) else ap - bp >= b.len * @sizeOf(T);
}

/// Swap red and blue in complete RGB frames. Exact in-place or disjoint output
/// is allowed. Partial trailing frames and the output suffix remain untouched.
pub fn swapRgb(src: []const u8, out: []u8) usize {
    return swapRgbInterleaved(src, out);
}

/// Same operation on RGBA frames, preserving alpha.
pub inline fn swapRgba(src: []const u8, out: []u8) usize {
    const bytes = @min(src.len, out.len) / 4 * 4;
    const input = src[0..bytes];
    const output = out[0..bytes];
    std.debug.assert(input.ptr == output.ptr or disjoint(u8, input, output));
    // A pure RGBA permutation needs no separate channel arithmetic. Keep
    // four independent vector blocks in the loop and access exact tails.
    const D = z.Block(u8, .{ .fixed = 16 });
    const indices = [16]usize{ 2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15 };
    var offset: usize = 0;
    while (bytes - offset >= 64) : (offset += 64) {
        var blocks: [4]D.V = undefined;
        inline for (0..4) |block| {
            blocks[block] = D.shuffle(D.load(input[offset + block * 16 ..]), indices);
        }
        inline for (0..4) |block| D.store(output[offset + block * 16 ..], blocks[block]);
    }
    while (bytes - offset >= 16) : (offset += 16) {
        D.store(output[offset..], D.shuffle(D.load(input[offset..]), indices));
    }
    while (offset < bytes) : (offset += 4) {
        const value = std.mem.readInt(u32, input[offset..][0..4], .little);
        std.mem.writeInt(u32, output[offset..][0..4], std.math.rotr(u32, @byteSwap(value), 8), .little);
    }
    return bytes;
}

fn swapRgbInterleaved(src: []const u8, out: []u8) usize {
    const channels = 3;
    const frames = @min(src.len, out.len) / channels;
    const bytes = frames * channels;
    const input = src[0..bytes];
    const output = out[0..bytes];
    std.debug.assert(input.ptr == output.ptr or disjoint(u8, input, output));
    // Keep the layout operation small while retaining the object's ISA.
    const D = z.Block(u8, .{ .cap = 16 });
    var chunks = D.chunks(frames);
    while (chunks.full()) |block| {
        var planes = block.loadInterleaved(channels, input);
        std.mem.swap(D.V, &planes[0], &planes[2]);
        block.storeInterleaved(channels, output, planes);
    }
    if (chunks.tail()) |tail| {
        var planes = tail.loadInterleavedOr(channels, input, @splat(0));
        std.mem.swap(D.V, &planes[0], &planes[2]);
        tail.storeInterleaved(channels, output, planes);
    }
    return bytes;
}

/// Interleave planar stereo without allocation. Output must be disjoint from
/// both processed inputs. Returns the number of written f32 elements.
pub fn stereo(left: []const f32, right: []const f32, out: []f32) usize {
    const frames = @min(left.len, right.len, out.len / 2);
    const output = out[0 .. frames * 2];
    std.debug.assert(disjoint(f32, left[0..frames], output) and disjoint(f32, right[0..frames], output));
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
