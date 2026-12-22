const std = @import("std");
const zev = @import("zev");
const previous = @import("zev_previous");

pub const Mode = enum { previous_a, previous_b, current, highway_popcnt, highway_sums8 };
pub const modes = std.meta.tags(Mode);
pub const Entry = *const fn ([*]const u8, usize) callconv(.c) usize;
pub const current_lanes = zev.Block(u8, .native).N;
pub const previous_lanes = previous.Block(u8, .native).N;

extern fn count_bytes_highway_popcnt([*]const u8, usize) usize;
extern fn count_bytes_highway_sums8([*]const u8, usize) usize;

fn starts(comptime D: type, value: D.V) D.Mask {
    return D.ne(value & D.splat(0xc0), D.splat(0x80));
}

noinline fn count_bytes_current(bytes: [*]const u8, len: usize) align(64) callconv(.c) usize {
    return @call(.always_inline, zev.countIf, .{ u8, bytes[0..len], starts });
}

noinline fn count_bytes_previous(bytes: [*]const u8, len: usize) align(64) callconv(.c) usize {
    return @call(.always_inline, previous.countIf, .{ u8, bytes[0..len], starts });
}

pub fn entry(mode: Mode) Entry {
    return switch (mode) {
        .previous_a, .previous_b => count_bytes_previous,
        .current => count_bytes_current,
        .highway_popcnt => count_bytes_highway_popcnt,
        .highway_sums8 => count_bytes_highway_sums8,
    };
}

comptime {
    @export(&count_bytes_current, .{ .name = "count_bytes_current" });
    @export(&count_bytes_previous, .{ .name = "count_bytes_previous" });
}
