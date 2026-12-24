const std = @import("std");

pub const Window = struct {
    bytes: []const u8,
    start: u3,
    end: u3,

    // The caller handles empty logical slices before taking a window.
    pub inline fn checked(bitmap: []const u8, bit_offset: usize, len: usize) error{BitmapOutOfBounds}!Window {
        const end = std.math.add(usize, bit_offset, len) catch return error.BitmapOutOfBounds;
        const limit = end / 8 + @intFromBool(end % 8 != 0);
        if (limit > bitmap.len) return error.BitmapOutOfBounds;
        return .{ .bytes = bitmap[bit_offset / 8 .. limit], .start = @truncate(bit_offset), .end = @truncate(end) };
    }

    pub inline fn countShort(bitmap: []const u8, head: u8, tail: u8) usize {
        if (bitmap.len == 8) {
            const mask = @as(u64, head) | 0x00ff_ffff_ffff_ff00 | (@as(u64, tail) << 56);
            return @popCount(std.mem.readInt(u64, bitmap[0..8], .little) & mask);
        }
        if (bitmap.len == 9) {
            const mask = @as(u64, head) | 0xffff_ffff_ffff_ff00;
            return @as(usize, @popCount(std.mem.readInt(u64, bitmap[0..8], .little) & mask)) +
                @popCount(bitmap[8] & tail);
        }
        if (bitmap.len == 4) {
            const mask = @as(u32, head) | 0x00ff_ff00 | (@as(u32, tail) << 24);
            return @popCount(std.mem.readInt(u32, bitmap[0..4], .little) & mask);
        }
        if (bitmap.len > 4) {
            const lo = std.mem.readInt(u32, bitmap[0..4], .little) & (@as(u32, head) | 0xffff_ff00);
            const hi = std.mem.readInt(u32, bitmap[bitmap.len - 4 ..][0..4], .little) & (0x00ff_ffff | (@as(u32, tail) << 24));
            const shift: u5 = @intCast((8 - bitmap.len) * 8);
            return @as(usize, @popCount(lo)) + @popCount(hi >> shift);
        }
        var count: usize = @as(usize, @popCount(bitmap[0] & head)) + @popCount(bitmap[bitmap.len - 1] & tail);
        if (bitmap.len == 3) count += @popCount(bitmap[1]);
        return count;
    }

    pub fn population(window: Window) usize {
        const bitmap = window.bytes;
        const head = @as(u8, 0xff) << window.start;
        const tail = window.tailMask();
        if (bitmap.len == 1) return @popCount(bitmap[0] & head & tail);
        if (bitmap.len <= 9) return countShort(bitmap, head, tail);
        const last = bitmap.len - 1;
        var count: usize = @as(usize, @popCount(bitmap[0] & head)) + @popCount(bitmap[last] & tail);
        const interior = bitmap[1..last];
        // Shift the already counted bytes out of the overlapping final word.
        const prefix = std.mem.alignBackward(usize, interior.len - 1, 8);
        var index: usize = 0;
        while (index < prefix) : (index += 8)
            count += @popCount(std.mem.readInt(u64, interior[index..][0..8], .little));
        const tail_word = std.mem.readInt(u64, interior[interior.len - 8 ..][0..8], .little);
        const shift: u6 = @intCast((8 - (interior.len - prefix)) * 8);
        count += @popCount(tail_word >> shift);
        return count;
    }

    pub inline fn tailMask(window: Window) u8 {
        return if (window.end == 0) 0xff else (@as(u8, 1) << window.end) - 1;
    }
};
