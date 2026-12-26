const std = @import("std");

pub const Features = std.Target.Cpu.Feature.Set;
pub const Mode = enum { direct, runtime, auto };
pub const ModeReason = enum { explicit_direct, native_target, nonbaseline_target, unsupported_platform, no_candidates, runtime_selected };
pub const Profile = enum { base, x86_v2, x86_v3, x86_v4, x86_v4_vpopcntdq, x86_vpclmul, x86_pclmul, x86_sse42, arm_dotprod, arm_i8mm, arm_fp16, arm_neon, arm_pmull, arm_crc32, arm_sve, riscv_v };
pub const Truth = enum { unknown, no, yes };
pub const Scope = enum { unknown, process, thread };
pub const Pick = enum { planned, available };
pub const Reason = enum { eligible, not_built, isa_missing, os_state_missing, probe_unknown, scope_mismatch, disabled, below_required_length, below_preferred_length, unplanned, lower_priority };
pub const ProbeFailure = struct {
    stage: enum { platform, cpuid, online_before, cpuinfo, online_after, auxv, sysctl, sve_state, rvv_state, hwprobe, thread_scope },
    reason: enum { unsupported_platform, open_failed, read_failed, invalid_data, incomplete_data, scope_changed, capability_unknown },
};

/// Plain facts for the pure selector. This type carries no executable addresses.
pub const Evidence = struct {
    arch: std.Target.Cpu.Arch,
    os: std.Target.Os.Tag,
    abi: std.Target.Abi,
    yes: Features = .empty,
    known: Features = .empty,
    xsave: Truth = .unknown,
    avx: Truth = .unknown,
    avx512: Truth = .unknown,
    sve: Truth = .unknown,
    sve_vector_bytes: ?u16 = null,
    rvv: Truth = .unknown,
    rvv_control: ?u8 = null,
    scope: Scope = .unknown,
    source: enum { baseline, cpuid_cpuinfo, hwcap, sysctl, hwprobe } = .baseline,
    failure: ?ProbeFailure = null,
};

pub const Candidate = struct {
    profile: Profile,
    arch: std.Target.Cpu.Arch,
    os: std.Target.Os.Tag,
    abi: std.Target.Abi,
    need: Features,
    need_xsave: bool = false,
    need_avx: bool = false,
    need_avx512: bool = false,
    need_sve: bool = false,
    need_rvv: bool = false,
    scope: Scope = .process,
    requires_len: usize = 0,
    prefer_from: ?usize = null,
};

pub const Policy = struct {
    pick: Pick = .planned,
    deny: std.EnumSet(Profile) = .empty,
    require: ?Profile = null,
};

pub fn subset(a: Features, b: Features) bool {
    for (a.ints, b.ints) |need, have| if (need & ~have != 0) return false;
    return true;
}

pub fn eligible(candidate: Candidate, host: Evidence, policy: Policy) Reason {
    if (candidate.arch != host.arch or candidate.os != host.os or candidate.abi != host.abi) return .scope_mismatch;
    if (policy.deny.contains(candidate.profile)) return .disabled;
    // Thread-local facts cannot authorize a Plan shared across a process.
    // Thread candidates may additionally depend on thread vector state, which
    // a process snapshot does not establish. Unknown scopes authorize neither.
    if (candidate.scope == .unknown) return .scope_mismatch;
    if (host.scope != candidate.scope) return if (host.scope == .unknown and host.failure != null) .probe_unknown else .scope_mismatch;
    if (!subset(candidate.need, host.known)) return .probe_unknown;
    if (!subset(candidate.need, host.yes)) return .isa_missing;
    if ((candidate.need_xsave and host.xsave == .unknown) or (candidate.need_avx and host.avx == .unknown) or
        (candidate.need_avx512 and host.avx512 == .unknown) or (candidate.need_sve and host.sve == .unknown) or (candidate.need_rvv and host.rvv == .unknown)) return .probe_unknown;
    if ((candidate.need_xsave and host.xsave != .yes) or (candidate.need_avx and host.avx != .yes) or
        (candidate.need_avx512 and host.avx512 != .yes) or (candidate.need_sve and host.sve != .yes) or (candidate.need_rvv and host.rvv != .yes)) return .os_state_missing;
    return .eligible;
}
