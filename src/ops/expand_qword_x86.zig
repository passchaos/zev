const permuteDwords = @import("../intrinsics/x86_avx2.zig").permuteDwords;
const Dwords = @Vector(8, i32);
const Controls = @Vector(8, i8);
const Placement = enum { prefix, suffix };

// VPERMD moves both dwords of each qword as adjacent pairs.
// Direct 32-bit rows avoid a port-5 VPMOVSXBD before VPERMD; inactive lanes
// hold -1 so the sign bit also drives the VBLENDVPS fill mask.
fn rankTable(comptime placement: Placement) [16]Dwords {
    var table: [16]Dwords = undefined;
    for (&table, 0..) |*row, bits| {
        var rank: i32 = if (placement == .suffix) 4 - @as(i32, @intCast(@popCount(bits))) else 0;
        for (0..4) |lane| {
            const selected = bits & (@as(usize, 1) << @intCast(lane)) != 0;
            const low: i32 = if (selected) rank * 2 else -1;
            row[2 * lane] = low;
            row[2 * lane + 1] = if (selected) low + 1 else -1;
            rank += @intFromBool(selected);
        }
    }
    return table;
}

fn loadRankTable() [16]Controls {
    var table: [16]Controls = undefined;
    for (&table, 0..) |*row, bits| {
        var rank: i8 = 0;
        for (0..4) |lane| {
            const selected = bits & (@as(usize, 1) << @intCast(lane)) != 0;
            const low: i8 = if (selected) rank * 2 else 6;
            row[2 * lane] = low;
            row[2 * lane + 1] = low + 1;
            rank += @intFromBool(selected);
        }
    }
    return table;
}

const register_controls: [16]Dwords align(64) = rankTable(.prefix);
const load_controls = loadRankTable();
const suffix_controls: [16]Dwords align(64) = rankTable(.suffix);

inline fn permuteFill(comptime T: type, value: @Vector(4, T), control: Dwords, fill: T) @Vector(4, T) {
    const values = permuteDwords(@bitCast(value), control);
    const fills: Dwords = @bitCast(@as(@Vector(4, T), @splat(fill)));
    const fill_mask = control >> @as(@Vector(8, u5), @splat(31));
    return @bitCast((values & ~fill_mask) | (fills & fill_mask));
}

pub inline fn expand(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    return permuteFill(T, value, register_controls[bits], fill);
}

pub inline fn expandSuffix(comptime T: type, value: @Vector(4, T), bits: u4, fill: T) @Vector(4, T) {
    return permuteFill(T, value, suffix_controls[bits], fill);
}

pub inline fn load(comptime T: type, src: []const T, bits: u4, fill: T) @Vector(4, T) {
    if (bits == 0) return @splat(fill);
    if (bits == 15) return src[0..4].*;
    const count: usize = @popCount(bits);
    const prefix = src[0..count];
    // For lengths 1 through 3 the first count lanes are in order. Lane
    // three supplies the fill from the same permutation as the source.
    const values: @Vector(4, T) = .{ prefix[0], prefix[count / 2], prefix[count - 1], fill };
    const control: Dwords = load_controls[bits];
    return @bitCast(permuteDwords(@bitCast(values), control));
}
