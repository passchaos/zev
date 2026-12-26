const std = @import("std");
const m = @import("../dispatch/model.zig");
const rules = @import("../dispatch/feature_rules.zig");

pub fn arch(id: m.Profile) ?std.Target.Cpu.Arch {
    return switch (id) {
        .base => null,
        .arm_dotprod, .arm_i8mm, .arm_fp16, .arm_neon, .arm_pmull, .arm_crc32, .arm_sve => .aarch64,
        .riscv_v => .riscv64,
        else => .x86_64,
    };
}

pub fn query(base: std.Target.Query, id: m.Profile) std.Target.Query {
    var q = base;
    q.cpu_features_add = .empty;
    q.cpu_features_sub = .empty;
    q.cpu_model = .baseline;
    switch (id) {
        .base => {},
        .x86_v2 => q.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v2 },
        .x86_v3 => q.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 },
        .x86_v4, .x86_v4_vpopcntdq => {
            q.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v4 };
            if (id == .x86_v4_vpopcntdq) q.cpu_features_add = std.Target.x86.featureSet(&.{.avx512vpopcntdq});
        },
        .x86_vpclmul => q.cpu_features_add = std.Target.x86.featureSet(&.{ .sse4_2, .pclmul, .xsave, .avx2, .vpclmulqdq }),
        .x86_pclmul => q.cpu_features_add = std.Target.x86.featureSet(&.{.pclmul}),
        .x86_sse42 => q.cpu_features_add = std.Target.x86.featureSet(&.{.sse4_2}),
        .arm_dotprod => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.dotprod}),
        .arm_i8mm => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.i8mm}),
        .arm_fp16 => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.fullfp16}),
        .arm_neon => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.neon}),
        .arm_pmull => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.aes}),
        .arm_crc32 => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.crc}),
        .arm_sve => q.cpu_features_add = std.Target.aarch64.featureSet(&.{.sve}),
        .riscv_v => q.cpu_features_add = std.Target.riscv.featureSet(&.{.v}),
    }
    return q;
}

pub fn runtimeSupported(target: std.Target, scope: m.Scope) bool {
    return (target.cpu.arch == .x86_64 and target.os.tag == .linux) or
        (target.cpu.arch == .aarch64 and (target.os.tag == .linux or target.os.tag == .macos)) or
        (target.cpu.arch == .riscv64 and target.os.tag == .linux and scope == .thread);
}

pub fn standardBaseline(q: std.Target.Query) bool {
    return (q.cpu_model == .baseline or (q.cpu_model == .determined_by_arch_os and q.cpu_arch != null)) and q.cpu_features_add.isEmpty() and q.cpu_features_sub.isEmpty();
}

/// Every feature beyond the promised baseline is classified independently.
pub fn requirements(base: std.Target, candidate: std.Target) m.Features {
    var need = candidate.cpu.features;
    if (candidate.cpu.arch == .x86_64) {
        // These compiler-model entries describe scheduling/cost, not permission
        // to execute an ISA. The corresponding real ISA features remain required.
        need.removeFeatureSet(std.Target.x86.featureSet(&.{
            .prefer_256_bit,                .allow_light_256_bit, .false_deps_lzcnt_tzcnt, .false_deps_popcnt,
            .fast_15bytenop,                .fast_scalar_fsqrt,   .fast_shld_rotate,       .fast_variable_crosslane_shuffle,
            .fast_variable_perlane_shuffle, .fast_gather,         .fast_vector_fsqrt,      .slow_unaligned_mem_32,
        }));
    }
    for (0..m.Features.needed_bit_count) |i| {
        const index: m.Features.Index = @intCast(i);
        if (!need.isEnabled(index) or base.cpu.features.isEnabled(index)) continue;
        var found = false;
        if (candidate.cpu.arch == .x86_64) {
            for (rules.x86) |rule| if (@intFromEnum(rule.feature) == i) {
                found = true;
                break;
            };
        } else if (candidate.cpu.arch == .aarch64) {
            for (rules.arm) |rule| if (@intFromEnum(rule.feature) == i) {
                found = true;
                break;
            };
        } else if (candidate.cpu.arch == .riscv64) {
            found = @import("../dispatch/rvv_features.zig").standard.isEnabled(index);
        }
        if (!found) std.debug.panic("zev cannot publish unclassified target feature {s}", .{candidate.cpu.arch.allFeaturesList()[i].name});
    }
    return need;
}
