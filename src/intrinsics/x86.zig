const std = @import("std");
const builtin = @import("builtin");

/// One PCLMULQDQ. Lanes are selected explicitly and the full 128-bit polynomial
/// product is returned. This is not an IEEE CRC-32 / CRC-32C interchangeability API.
pub inline fn carrylessMul(a: @Vector(2, u64), b: @Vector(2, u64), comptime a_lane: u1, comptime b_lane: u1) @Vector(2, u64) {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
        @compileError("zev carrylessMul requires an x86_64 object compiled with pclmul");
    const immediate: u8 = @as(u8, a_lane) | (@as(u8, b_lane) << 4);
    var result = a;
    asm ("pclmulqdq $" ++ std.fmt.comptimePrint("0x{x}", .{immediate}) ++ ", %[key], %[value]"
        : [value] "+x" (result),
        : [key] "x" (b),
    );
    return result;
}

/// Eight little-endian bytes on a raw CRC-32C accumulator; no complement.
pub inline fn crc32CWord(accumulator: u32, word: u64) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        @compileError("zev crc32CWord requires an x86_64 object compiled with sse4_2");
    var result: u64 = accumulator;
    asm ("crc32q %[word], %[acc]"
        : [acc] "+r" (result),
        : [word] "r" (word),
    );
    return @truncate(result);
}

pub inline fn crc32CByte(accumulator: u32, byte: u8) u32 {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        @compileError("zev crc32CByte requires an x86_64 object compiled with sse4_2");
    var result = accumulator;
    // Explicit widths also work on stock Zig's self-hosted Debug backend.
    asm ("crc32 %[byte], %[acc]"
        : [acc] "+{eax}" (result),
        : [byte] "{cl}" (byte),
    );
    return result;
}
