const std = @import("std");

// Each entry packs the selected lanes of an eight-byte group in order.
// A 255 index zeros an unused byte in both TBL and PSHUFB.
pub const permutations: [256]u64 align(64) = blk: {
    @setEvalBranchQuota(8_000);
    var table: [256]u64 = undefined;
    for (&table, 0..) |*entry, bits| {
        var lanes: [8]u8 = @splat(255);
        var next: usize = 0;
        for (0..8) |lane| {
            if ((bits >> @intCast(lane)) & 1 == 0) continue;
            lanes[next] = @intCast(lane);
            next += 1;
        }
        entry.* = @bitCast(lanes);
    }
    break :blk table;
};

pub const counts: [256]u8 = blk: {
    var table: [256]u8 = undefined;
    for (&table, 0..) |*count, bits| count.* = @popCount(bits);
    break :blk table;
};

pub inline fn storeHalf(dst: []u8, word: u64) void {
    const n = dst.len;
    if (n == 8) {
        std.mem.writeInt(u64, dst[0..8], word, .little);
    } else if (n >= 4) {
        // The first and last words may overlap but stay in the exact prefix.
        const offset: u6 = @intCast((n - 4) * 8);
        std.mem.writeInt(u32, dst[0..4], @truncate(word), .little);
        std.mem.writeInt(u32, dst[n - 4 ..][0..4], @truncate(word >> offset), .little);
    } else if (n >= 2) {
        const offset: u6 = @intCast((n - 2) * 8);
        std.mem.writeInt(u16, dst[0..2], @truncate(word), .little);
        std.mem.writeInt(u16, dst[n - 2 ..][0..2], @truncate(word >> offset), .little);
    } else if (n != 0) {
        dst[0] = @truncate(word);
    }
}
