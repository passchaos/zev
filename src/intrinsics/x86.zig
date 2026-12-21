const std = @import("std");
const builtin = @import("builtin");

fn requirePackedBackend() void {
    // Stock 0.16's self-hosted x86 encoder rejects packed asm operands.
    // The stock LLVM backend emits the same instructions in every optimize mode.
    if (comptime builtin.zig_backend != .stage2_llvm)
        @compileError("zev x86 packed intrinsics require Zig's LLVM backend (-fllvm)");
}

fn requireSse2() void {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .sse2))
        @compileError("zev packed integer instruction requires an x86_64 object compiled with sse2");
    requirePackedBackend();
}

/// One PSHUFB: each low nibble selects a byte, and bit 7 requests zero.
/// Indices 16..127 alias 0..15; use Block.tableLookup for zero on all invalid indices.
pub inline fn shuffleBytes(value: @Vector(16, u8), indices: @Vector(16, u8)) @Vector(16, u8) {
    if (comptime builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3))
        @compileError("zev shuffleBytes requires an x86_64 object compiled with ssse3");
    requirePackedBackend();
    var result = value;
    asm ("pshufb %[indices], %[result]"
        : [result] "+x" (result),
        : [indices] "x" (indices),
    );
    return result;
}

/// One PMULHUW, the high sixteen bits of each unsigned 16x16 product.
pub inline fn mulHighU16(a: @Vector(8, u16), b: @Vector(8, u16)) @Vector(8, u16) {
    requireSse2();
    var result = a;
    asm ("pmulhuw %[b], %[result]"
        : [result] "+x" (result),
        : [b] "x" (b),
    );
    return result;
}

/// One PMULHW, the high sixteen bits of each signed 16x16 product.
pub inline fn mulHighI16(a: @Vector(8, i16), b: @Vector(8, i16)) @Vector(8, i16) {
    requireSse2();
    var result = a;
    asm ("pmulhw %[b], %[result]"
        : [result] "+x" (result),
        : [b] "x" (b),
    );
    return result;
}

/// One PAVGB, ceil((a+b)/2) without overflow.
pub inline fn averageU8(a: @Vector(16, u8), b: @Vector(16, u8)) @Vector(16, u8) {
    requireSse2();
    var result = a;
    asm ("pavgb %[b], %[result]"
        : [result] "+x" (result),
        : [b] "x" (b),
    );
    return result;
}

/// One PAVGW, ceil((a+b)/2) without overflow.
pub inline fn averageU16(a: @Vector(8, u16), b: @Vector(8, u16)) @Vector(8, u16) {
    requireSse2();
    var result = a;
    asm ("pavgw %[b], %[result]"
        : [result] "+x" (result),
        : [b] "x" (b),
    );
    return result;
}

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
