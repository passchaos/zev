const std = @import("std");
const builtin = @import("builtin");
pub const loadInterleaved128 = @import("aarch64_memory.zig").loadInterleaved128;
pub const storeInterleaved128 = @import("aarch64_memory.zig").storeInterleaved128;
pub const loadInterleaved64 = @import("aarch64_memory.zig").loadInterleaved64;
pub const storeInterleaved64 = @import("aarch64_memory.zig").storeInterleaved64;

/// One TBL, selecting from sixteen bytes; every index >= 16 produces zero.
pub inline fn tableLookup(table: @Vector(16, u8), indices: @Vector(16, u8)) @Vector(16, u8) {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon))
        @compileError("zev tableLookup requires an aarch64 object compiled with neon");
    return asm ("tbl %[result].16b, {%[table].16b}, %[indices].16b"
        : [result] "=w" (-> @Vector(16, u8)),
        : [table] "w" (table),
          [indices] "w" (indices),
    );
}

/// Full 64x64 polynomial product. LLVM's aes feature admits AES and PMULL;
/// runtime objects must additionally establish both capabilities via a Plan.
pub inline fn carrylessMul(a: @Vector(2, u64), b: @Vector(2, u64), comptime a_lane: u1, comptime b_lane: u1) @Vector(2, u64) {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
        @compileError("zev carrylessMul requires an aarch64 object compiled with aes (PMULL)");
    if (comptime a_lane == 1 and b_lane == 1) {
        return asm ("pmull2 %[product].1q, %[a].2d, %[b].2d"
            : [product] "=w" (-> @Vector(2, u64)),
            : [a] "w" (a),
              [b] "w" (b),
        );
    }
    const left = if (comptime a_lane == 0) a else @shuffle(u64, a, a, @Vector(2, i32){ 1, 0 });
    const right = if (comptime b_lane == 0) b else @shuffle(u64, b, b, @Vector(2, i32){ 1, 0 });
    return asm ("pmull %[product].1q, %[a].1d, %[b].1d"
        : [product] "=w" (-> @Vector(2, u64)),
        : [a] "w" (left),
          [b] "w" (right),
    );
}

/// CRC-32C of eight little-endian bytes in a u64 word, on a raw accumulator.
/// Initial/final complement belongs to the caller; IEEE uses another polynomial.
pub inline fn crc32CWord(accumulator: u32, word: u64) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc))
        @compileError("zev crc32CWord requires an aarch64 object compiled with crc");
    var result = accumulator;
    // Stock Zig formats unconstrained AArch64 GPR operands as x registers.
    // Bind the 32-bit accumulator explicitly; the word remains a u64 register.
    asm ("crc32cx w0, w0, %[word]"
        : [acc] "+{w0}" (result),
        : [word] "r" (word),
    );
    return result;
}

/// One byte on a raw IEEE CRC-32 accumulator. Distinct from CRC-32C.
pub inline fn crc32Byte(accumulator: u32, byte: u8) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc))
        @compileError("zev crc32Byte requires an aarch64 object compiled with crc");
    var result = accumulator;
    asm ("crc32b w0, w0, w1"
        : [acc] "+{w0}" (result),
        : [byte] "{w1}" (@as(u32, byte)),
    );
    return result;
}

pub inline fn crc32CByte(accumulator: u32, byte: u8) u32 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc))
        @compileError("zev crc32CByte requires an aarch64 object compiled with crc");
    var result = accumulator;
    asm ("crc32cb w0, w0, w1"
        : [acc] "+{w0}" (result),
        : [byte] "{w1}" (@as(u32, byte)),
    );
    return result;
}

/// Exact unsigned sum of sixteen bytes (0..4080). UADDLV followed by a scalar
/// register transfer; requires baseline NEON, with no wrapping or saturation.
pub inline fn sumU8(value: @Vector(16, u8)) u16 {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon))
        @compileError("zev byte sum requires an aarch64 object compiled with neon");
    const result = asm ("uaddlv h0, %[value].16b"
        : [result] "={v0}" (-> @Vector(8, u16)),
        : [value] "w" (value),
    );
    return result[0];
}

fn requireDot() void {
    if (comptime builtin.cpu.arch != .aarch64 or !std.Target.aarch64.featureSetHas(builtin.cpu.features, .dotprod))
        @compileError("zev dot product requires an aarch64 object compiled with dotprod");
}

/// One UDOT. Each group of four byte products is added to its u32 accumulator,
/// with wrapping integer semantics.
pub inline fn dotU8(acc: @Vector(4, u32), a: @Vector(16, u8), b: @Vector(16, u8)) @Vector(4, u32) {
    requireDot();
    var result = acc;
    asm ("udot %[acc].4s, %[a].16b, %[b].16b"
        : [acc] "+w" (result),
        : [a] "w" (a),
          [b] "w" (b),
    );
    return result;
}

/// One SDOT, grouping four signed byte products per i32 accumulator, wrapping.
pub inline fn dotI8(acc: @Vector(4, i32), a: @Vector(16, i8), b: @Vector(16, i8)) @Vector(4, i32) {
    requireDot();
    var result = acc;
    asm ("sdot %[acc].4s, %[a].16b, %[b].16b"
        : [acc] "+w" (result),
        : [a] "w" (a),
          [b] "w" (b),
    );
    return result;
}
