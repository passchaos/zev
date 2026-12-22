const std = @import("std");
const m = @import("model.zig");

pub const Capabilities = struct { hwcap: ?u64 = null, hwcap2: ?u64 = null };
pub const ReadError = error{ OpenFailed, ReadFailed, IncompleteAuxv, InvalidAuxv };

pub fn read(io: std.Io) ReadError!Capabilities {
    const file = std.Io.Dir.cwd().openFile(io, "/proc/self/auxv", .{}) catch return error.OpenFailed;
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &buffer);
    var bytes: [4096]u8 = undefined;
    const len = reader.interface.readSliceShort(&bytes) catch return error.ReadFailed;
    if (len == bytes.len) return error.IncompleteAuxv;
    return parse(bytes[0..len]);
}

pub fn failure(err: ReadError) m.ProbeFailure {
    return .{ .stage = .auxv, .reason = switch (err) {
        error.OpenFailed => .open_failed,
        error.ReadFailed => .read_failed,
        error.IncompleteAuxv => .incomplete_data,
        error.InvalidAuxv => .invalid_data,
    } };
}

/// ELF64 little-endian auxv: validate the whole sequence before returning facts.
pub fn parse(bytes: []const u8) error{ IncompleteAuxv, InvalidAuxv }!Capabilities {
    if (bytes.len == 0) return error.IncompleteAuxv;
    if (bytes.len % 16 != 0) return error.InvalidAuxv;
    var result: Capabilities = .{};
    var offset: usize = 0;
    while (offset < bytes.len) : (offset += 16) {
        const tag = std.mem.readInt(u64, bytes[offset..][0..8], .little);
        const value = std.mem.readInt(u64, bytes[offset + 8 ..][0..8], .little);
        if (tag == std.elf.AT_NULL) return result;
        const field = if (tag == std.elf.AT_HWCAP) &result.hwcap else if (tag == std.elf.AT_HWCAP2) &result.hwcap2 else continue;
        if (field.* != null) return error.InvalidAuxv;
        field.* = value;
    }
    return error.IncompleteAuxv;
}
