const std = @import("std");

pub const X86Rule = struct { feature: std.Target.x86.Feature, leaf: u32, register: enum { ecx, edx, ebx }, bit: u5, linux: []const u8 };
pub const x86 = [_]X86Rule{
    .{ .feature = .sse3, .leaf = 1, .register = .ecx, .bit = 0, .linux = "pni" },
    .{ .feature = .pclmul, .leaf = 1, .register = .ecx, .bit = 1, .linux = "pclmulqdq" },
    .{ .feature = .ssse3, .leaf = 1, .register = .ecx, .bit = 9, .linux = "ssse3" },
    .{ .feature = .fma, .leaf = 1, .register = .ecx, .bit = 12, .linux = "fma" },
    .{ .feature = .cx16, .leaf = 1, .register = .ecx, .bit = 13, .linux = "cx16" },
    .{ .feature = .sse4_1, .leaf = 1, .register = .ecx, .bit = 19, .linux = "sse4_1" },
    .{ .feature = .sse4_2, .leaf = 1, .register = .ecx, .bit = 20, .linux = "sse4_2" },
    .{ .feature = .crc32, .leaf = 1, .register = .ecx, .bit = 20, .linux = "sse4_2" },
    .{ .feature = .movbe, .leaf = 1, .register = .ecx, .bit = 22, .linux = "movbe" },
    .{ .feature = .popcnt, .leaf = 1, .register = .ecx, .bit = 23, .linux = "popcnt" },
    .{ .feature = .xsave, .leaf = 1, .register = .ecx, .bit = 26, .linux = "xsave" },
    .{ .feature = .avx, .leaf = 1, .register = .ecx, .bit = 28, .linux = "avx" },
    .{ .feature = .f16c, .leaf = 1, .register = .ecx, .bit = 29, .linux = "f16c" },
    .{ .feature = .bmi, .leaf = 7, .register = .ebx, .bit = 3, .linux = "bmi1" },
    .{ .feature = .avx2, .leaf = 7, .register = .ebx, .bit = 5, .linux = "avx2" },
    .{ .feature = .bmi2, .leaf = 7, .register = .ebx, .bit = 8, .linux = "bmi2" },
    .{ .feature = .avx512f, .leaf = 7, .register = .ebx, .bit = 16, .linux = "avx512f" },
    .{ .feature = .avx512dq, .leaf = 7, .register = .ebx, .bit = 17, .linux = "avx512dq" },
    .{ .feature = .avx512cd, .leaf = 7, .register = .ebx, .bit = 28, .linux = "avx512cd" },
    .{ .feature = .avx512bw, .leaf = 7, .register = .ebx, .bit = 30, .linux = "avx512bw" },
    .{ .feature = .avx512vl, .leaf = 7, .register = .ebx, .bit = 31, .linux = "avx512vl" },
    .{ .feature = .avx512vpopcntdq, .leaf = 7, .register = .ecx, .bit = 14, .linux = "avx512_vpopcntdq" },
    .{ .feature = .sahf, .leaf = 0x80000001, .register = .ecx, .bit = 0, .linux = "lahf_lm" },
    .{ .feature = .lzcnt, .leaf = 0x80000001, .register = .ecx, .bit = 5, .linux = "abm" },
};

pub const ArmRule = struct { feature: std.Target.aarch64.Feature, sysctl: [:0]const u8, aux: u8, bit: u6, extra_bit: ?u6 = null };
pub const arm = [_]ArmRule{
    .{ .feature = .dotprod, .sysctl = "hw.optional.arm.FEAT_DotProd", .aux = 16, .bit = 20 },
    .{ .feature = .i8mm, .sysctl = "hw.optional.arm.FEAT_I8MM", .aux = 26, .bit = 13 },
    .{ .feature = .fullfp16, .sysctl = "hw.optional.arm.FEAT_FP16", .aux = 16, .bit = 10, .extra_bit = 9 },
};
