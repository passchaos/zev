const std = @import("std");
const text = @import("text");
const config = @import("library_config");

fn entry(io: *const std.Io, bytes: [*]const u8, len: usize) callconv(.c) usize {
    const ops = text.resolve(io.*, .{ .pick = .available }) catch return std.math.maxInt(usize);
    return ops.countStarts(bytes[0..len]);
}

fn identity() callconv(.c) [*]const u8 {
    return text.build_id.ptr;
}

comptime {
    @export(&entry, .{ .name = config.entry_symbol });
    @export(&identity, .{ .name = config.id_symbol });
}
