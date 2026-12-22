const std = @import("std");

// Linux HWPROBE's IMA_V certifies the ratified V 1.0 architecture, which
// includes these vector subsets and the 128-bit minimum VLEN. This is an
// architectural contract, not runtime expansion of Zig's CPU dependency graph.
pub const standard = std.Target.riscv.featureSet(&.{
    .v, .zve32x, .zve32f, .zve64x, .zve64f, .zve64d, .zvl32b, .zvl64b, .zvl128b,
});
