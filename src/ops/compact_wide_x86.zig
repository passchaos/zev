const bytes = @import("compact_bytes.zig");
const compact_x86 = @import("compact_x86.zig");
const permuteDwords = @import("../intrinsics/x86_avx2.zig").permuteDwords;

pub fn supported(comptime T: type) bool {
    return (@sizeOf(T) == 4 or @sizeOf(T) == 8) and compact_x86.supported(u8, 8);
}

const qword_indices: [16]@Vector(8, u8) = blk: {
    var table: [16]@Vector(8, u8) = undefined;
    for (&table, 0..) |*row, bits| {
        const slots: [8]u8 = @bitCast(bytes.permutations[bits]);
        for (0..4) |i| {
            row[2 * i] = slots[i] *% 2;
            row[2 * i + 1] = row[2 * i] + 1;
        }
    }
    break :blk table;
};

// Only the first popcount(bits) lanes are consumed by the caller.
pub inline fn pack(comptime T: type, value: @Vector(32 / @sizeOf(T), T), bits: @Int(.unsigned, 32 / @sizeOf(T))) @Vector(32 / @sizeOf(T), T) {
    const indices: @Vector(8, u8) = if (@sizeOf(T) == 4) @bitCast(bytes.permutations[bits]) else qword_indices[bits];
    return @bitCast(permuteDwords(@bitCast(value), indices));
}
