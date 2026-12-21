const abi = @import("abi");
const config = @import("config");
const Signature = switch (config.case) {
    0 => fn () ?usize,
    1 => fn (@Vector(4, u8)) void,
    2 => fn () []u8,
    3 => fn ([]align(8) u8) void,
    4 => fn ([:0]const u8) void,
    5 => fn (*const fn () void) void,
    6 => fn (?[]u8) void,
    7 => fn ([]struct { value: u32 }) void,
    8 => fn (anytype) void,
    9 => fn (...) callconv(.c) void,
    10 => fn (bool) void,
    11 => fn () u17,
    12 => fn (u17) void,
    else => @compileError("unknown ABI negative test"),
};
export fn force() void {
    _ = abi.parse(undefined, Signature);
}
