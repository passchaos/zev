const std = @import("std");

extern fn kernel_library_a(io: *const std.Io, bytes: [*]const u8, len: usize) usize;
extern fn kernel_library_b(io: *const std.Io, bytes: [*]const u8, len: usize) usize;
extern fn kernel_library_a_id() [*]const u8;
extern fn kernel_library_b_id() [*]const u8;

pub fn main(init: std.process.Init) !void {
    var input: [193]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 37);
    for (0..64) |offset| for (0..130) |len| {
        const bytes = input[offset..][0..len];
        var expected: usize = 0;
        for (bytes) |byte| expected += @intFromBool(byte < 128 or byte >= 192);
        if (kernel_library_a(&init.io, bytes.ptr, bytes.len) != expected) return error.BadLibraryA;
        if (kernel_library_b(&init.io, bytes.ptr, bytes.len) != expected) return error.BadLibraryB;
    };
    const a = kernel_library_a_id()[0..64];
    const b = kernel_library_b_id()[0..64];
    if (std.mem.eql(u8, a, b)) return error.SharedInstanceIdentity;
    std.debug.print("static libraries matched 8320 inputs, identities {s} {s}\n", .{ a, b });
}
