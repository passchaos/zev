const std = @import("std");
const m = @import("model.zig");
const selector = @import("selector.zig");
const probe = @import("probe.zig");

fn host(features: m.Features) m.Evidence {
    return .{ .arch = .x86_64, .os = .linux, .abi = .musl, .yes = features, .known = features, .scope = .process, .xsave = .yes, .avx = .yes, .avx512 = .yes };
}
fn candidate(id: m.Profile, need: m.Features, required: usize, preferred: ?usize) m.Candidate {
    return .{ .profile = id, .arch = .x86_64, .os = .linux, .abi = .musl, .need = need, .requires_len = required, .prefer_from = preferred };
}

test "planned selection implements priority sorted cuts and all boundaries" {
    const a = std.Target.x86.featureSet(&.{.avx512f});
    const b = std.Target.x86.featureSet(&.{.avx2});
    var all = a;
    all.addFeatureSet(b);
    const candidates = [_]m.Candidate{ candidate(.x86_v4, a, 0, 4096), candidate(.x86_v3, b, 0, 64) };
    const selected = try selector.select(2, candidates, host(all), .{});
    try std.testing.expectEqual(@as(usize, 3), selected.count);
    for ([_]usize{ 0, 1, 63 }) |len| try std.testing.expect(selected.at(len) == null);
    for ([_]usize{ 64, 65, 4095 }) |len| try std.testing.expectEqual(@as(?usize, 1), selected.at(len));
    for ([_]usize{ 4096, 4097, std.math.maxInt(usize) }) |len| try std.testing.expectEqual(@as(?usize, 0), selected.at(len));
    const reduced = try selector.select(2, candidates, host(b), .{});
    try std.testing.expectEqual(@as(usize, 2), reduced.count);
    try std.testing.expectEqual(@as(?usize, 1), reduced.at(4096));
}

test "forced and available selection preserve algorithm minimum length" {
    const features = std.Target.x86.featureSet(&.{.pclmul});
    const candidates = [_]m.Candidate{candidate(.x86_pclmul, features, 128, 512)};
    const planned = try selector.select(1, candidates, host(features), .{});
    const available = try selector.select(1, candidates, host(features), .{ .pick = .available });
    const forced = try selector.select(1, candidates, host(features), .{ .require = .x86_pclmul });
    for ([_]usize{ 0, 127 }) |len| {
        try std.testing.expect(planned.at(len) == null and available.at(len) == null and forced.at(len) == null);
    }
    for ([_]usize{ 128, 129, 511 }) |len| {
        try std.testing.expect(planned.at(len) == null);
        try std.testing.expectEqual(@as(?usize, 0), available.at(len));
        try std.testing.expectEqual(@as(?usize, 0), forced.at(len));
    }
    try std.testing.expectEqual(@as(?usize, 0), planned.at(512));
    try std.testing.expectError(error.UnavailableProfile, selector.select(1, candidates, host(.empty), .{ .require = .x86_pclmul }));
    try std.testing.expectError(error.UnavailableProfile, selector.select(1, candidates, host(features), .{ .require = .x86_pclmul, .deny = std.EnumSet(m.Profile).initOne(.x86_pclmul) }));
}

test "missing preference and lower preference never weaken safety" {
    const candidates = [_]m.Candidate{ candidate(.x86_v3, .empty, 128, null), candidate(.x86_v2, .empty, 256, 64) };
    const planned = try selector.select(2, candidates, host(.empty), .{});
    try std.testing.expectEqual(m.Reason.unplanned, planned.reasons[0]);
    try std.testing.expect(planned.at(255) == null);
    try std.testing.expectEqual(@as(?usize, 1), planned.at(256));
    const available = try selector.select(2, candidates, host(.empty), .{ .pick = .available });
    try std.testing.expectEqual(@as(?usize, 0), available.at(128));
}

test "unknown CPU bits OS state and scope remain separate rejection reasons" {
    const features = std.Target.x86.featureSet(&.{.avx2});
    var c = candidate(.x86_v3, features, 0, 0);
    c.need_avx = true;
    var h = host(features);
    h.known = .empty;
    try std.testing.expectEqual(m.Reason.probe_unknown, m.eligible(c, h, .{}));
    h.known = features;
    h.yes = .empty;
    try std.testing.expectEqual(m.Reason.isa_missing, m.eligible(c, h, .{}));
    h.yes = features;
    h.avx = .no;
    try std.testing.expectEqual(m.Reason.os_state_missing, m.eligible(c, h, .{}));
    h.avx = .unknown;
    try std.testing.expectEqual(m.Reason.probe_unknown, m.eligible(c, h, .{}));
    h.avx = .yes;
    h.scope = .unknown;
    try std.testing.expectEqual(m.Reason.scope_mismatch, m.eligible(c, h, .{}));
    h = host(features);
    h.arch = .aarch64;
    try std.testing.expectEqual(m.Reason.scope_mismatch, m.eligible(c, h, .{}));
}

test "EVEX512 and VPOPCNTDQ require independent ISA and AVX512 state" {
    const foundation = std.Target.x86.featureSet(&.{ .avx512f, .evex512 });
    var c = candidate(.x86_v4, foundation, 0, null);
    c.need_xsave = true;
    c.need_avx = true;
    c.need_avx512 = true;
    var h = host(foundation);
    try std.testing.expectEqual(m.Reason.eligible, m.eligible(c, h, .{}));
    h.avx512 = .no;
    try std.testing.expectEqual(m.Reason.os_state_missing, m.eligible(c, h, .{}));
    h = host(foundation);
    h.yes.removeFeature(@intFromEnum(std.Target.x86.Feature.avx512f));
    try std.testing.expectEqual(m.Reason.isa_missing, m.eligible(c, h, .{}));
    h = host(foundation);
    c.profile = .x86_v4_vpopcntdq;
    c.need.addFeature(@intFromEnum(std.Target.x86.Feature.avx512vpopcntdq));
    try std.testing.expectEqual(m.Reason.probe_unknown, m.eligible(c, h, .{}));
    h.known.addFeature(@intFromEnum(std.Target.x86.Feature.avx512vpopcntdq));
    try std.testing.expectEqual(m.Reason.isa_missing, m.eligible(c, h, .{}));
    h.yes.addFeature(@intFromEnum(std.Target.x86.Feature.avx512vpopcntdq));
    try std.testing.expectEqual(m.Reason.eligible, m.eligible(c, h, .{}));
}

test "thread and process scope guarantees cannot authorize each other" {
    const scopes = [_]m.Scope{ .unknown, .process, .thread };
    for (scopes) |required| for (scopes) |observed| {
        var c = candidate(.x86_v3, .empty, 0, 0);
        c.scope = required;
        var h = host(.empty);
        h.scope = observed;
        const expected: m.Reason = if (required != .unknown and required == observed) .eligible else .scope_mismatch;
        try std.testing.expectEqual(expected, m.eligible(c, h, .{}));
    };
    const c = candidate(.x86_v3, .empty, 0, 0);
    var h = host(.empty);
    h.scope = .thread;
    inline for (.{ m.Pick.planned, m.Pick.available }) |pick| {
        const plan = try selector.select(1, .{c}, h, .{ .pick = pick });
        try std.testing.expectEqual(m.Reason.scope_mismatch, plan.reasons[0]);
        for ([_]usize{ 0, 127, std.math.maxInt(usize) }) |len| try std.testing.expect(plan.at(len) == null);
    }
    try std.testing.expectError(error.UnavailableProfile, selector.select(1, .{c}, h, .{ .require = .x86_v3 }));
}

test "fresh real host snapshots preserve the floor and seal the scope" {
    const builtin = @import("builtin");
    const first = probe.probe(std.testing.io);
    const fresh = probe.probe(std.testing.io);
    for ([_]probe.Host{ first, fresh }) |snapshot| {
        const evidence = try probe.inspect(snapshot);
        try std.testing.expect(m.subset(builtin.cpu.features, evidence.yes));
        try std.testing.expect(m.subset(builtin.cpu.features, evidence.known));
        var altered = snapshot;
        altered._evidence.scope = if (evidence.scope == .process) .thread else .process;
        try std.testing.expectError(error.InvalidHost, probe.inspect(altered));
        var diagnostic = snapshot;
        diagnostic._evidence.failure = if (evidence.failure == null) .{ .stage = .auxv, .reason = .invalid_data } else null;
        try std.testing.expectError(error.InvalidHost, probe.inspect(diagnostic));
        var vector_state = snapshot;
        vector_state._evidence.sve = if (evidence.sve == .yes) .no else .yes;
        try std.testing.expectError(error.InvalidHost, probe.inspect(vector_state));
        var vector_length = snapshot;
        vector_length._evidence.sve_vector_bytes = if (evidence.sve_vector_bytes == null) 16 else null;
        try std.testing.expectError(error.InvalidHost, probe.inspect(vector_length));
    }
}

test "Linux disabled CPUID falls back without executing probe instructions" {
    const builtin = @import("builtin");
    if (comptime builtin.cpu.arch != .x86_64 or builtin.os.tag != .linux) return error.SkipZigTest;
    const linux = std.os.linux;
    // ARCH_SET_CPUID affects only this thread. Restore its original permission
    // before assertions or returning to the runner, even if the probe fails.
    const original = linux.syscall2(.arch_prctl, 0x1011, 0);
    if (original > 1) return error.SkipZigTest;
    if (linux.syscall2(.arch_prctl, 0x1012, 0) != 0) return error.SkipZigTest;
    var restored = false;
    defer if (!restored) {
        _ = linux.syscall2(.arch_prctl, 0x1012, original);
    };
    const snapshot = probe.probe(std.testing.io);
    const xcr0 = @import("x86_probe.zig").readXcr0IfEnabled();
    const restore = linux.syscall2(.arch_prctl, 0x1012, original);
    restored = restore == 0;
    try std.testing.expect(restored);
    const evidence = try probe.inspect(snapshot);
    try std.testing.expectEqual(@as(u64, 0), xcr0);
    try std.testing.expectEqual(m.Scope.unknown, evidence.scope);
    try std.testing.expectEqual(m.ProbeFailure{ .stage = .cpuid, .reason = .capability_unknown }, evidence.failure.?);
    try std.testing.expectEqualDeep(builtin.cpu.features, evidence.yes);
    try std.testing.expectEqualDeep(builtin.cpu.features, evidence.known);
    var c = candidate(.x86_v3, .empty, 0, 0);
    c.arch = builtin.cpu.arch;
    c.os = builtin.os.tag;
    c.abi = builtin.abi;
    const ordinary = try selector.select(1, .{c}, evidence, .{ .pick = .available });
    try std.testing.expect(ordinary.at(std.math.maxInt(usize)) == null);
    try std.testing.expectError(error.UnavailableProfile, selector.select(1, .{c}, evidence, .{ .require = .x86_v3 }));
}

test "probe failures distinguish unknown guarantees and preserve policy rejection" {
    const c = candidate(.x86_v3, .empty, 0, 0);
    var h = host(.empty);
    h.scope = .unknown;
    h.failure = .{ .stage = .online_after, .reason = .scope_changed };
    try std.testing.expectEqual(m.Reason.probe_unknown, m.eligible(c, h, .{}));
    const denied: m.Policy = .{ .deny = std.EnumSet(m.Profile).initOne(.x86_v3) };
    try std.testing.expectEqual(m.Reason.disabled, m.eligible(c, h, denied));
    const ordinary = try selector.select(1, .{c}, h, .{ .pick = .available });
    try std.testing.expect(ordinary.at(std.math.maxInt(usize)) == null);
    try std.testing.expectError(error.UnavailableProfile, selector.select(1, .{c}, h, .{ .require = .x86_v3 }));
    h.scope = .process;
    try std.testing.expectEqual(m.Reason.eligible, m.eligible(c, h, .{}));
}

test "SVE capability OS state and diagnostic VL are independent permissions" {
    const features = std.Target.aarch64.featureSet(&.{ .sve, .fullfp16 });
    var evidence: m.Evidence = .{ .arch = .aarch64, .os = .linux, .abi = .musl, .yes = features, .known = features, .scope = .process, .sve_vector_bytes = 256 };
    const c: m.Candidate = .{ .profile = .arm_sve, .arch = .aarch64, .os = .linux, .abi = .musl, .need = features, .need_sve = true };
    try std.testing.expectEqual(m.Reason.probe_unknown, m.eligible(c, evidence, .{}));
    evidence.sve = .no;
    try std.testing.expectEqual(m.Reason.os_state_missing, m.eligible(c, evidence, .{}));
    evidence.sve = .yes;
    try std.testing.expectEqual(m.Reason.eligible, m.eligible(c, evidence, .{}));
    evidence.yes.removeFeature(@intFromEnum(std.Target.aarch64.Feature.sve));
    try std.testing.expectEqual(m.Reason.isa_missing, m.eligible(c, evidence, .{}));
    evidence.yes = features;
    evidence.yes.removeFeature(@intFromEnum(std.Target.aarch64.Feature.fullfp16));
    try std.testing.expectEqual(m.Reason.isa_missing, m.eligible(c, evidence, .{}));
    evidence.yes = features;
    evidence.scope = .thread;
    try std.testing.expectEqual(m.Reason.scope_mismatch, m.eligible(c, evidence, .{}));
}

test "SVE thread vector length accepts real encoded lengths and rejects unknown state" {
    const vectorBytes = @import("sve_state.zig").vectorBytes;
    for ([_]usize{ 16, 32, 64, 128, 256 }) |bytes| {
        try std.testing.expectEqual(@as(?u16, @intCast(bytes)), vectorBytes(bytes));
        try std.testing.expectEqual(@as(?u16, @intCast(bytes)), vectorBytes(bytes | std.os.linux.PR.SVE_VL_INHERIT));
    }
    for ([_]usize{ 0, 1, 15, 17, 272, std.math.maxInt(usize), 16 | std.os.linux.PR.SVE_SET_VL_ONEXEC }) |invalid| {
        try std.testing.expect(vectorBytes(invalid) == null);
    }
}

test "RVV current permission never comes from next exec or inherit flags" {
    const rvv = @import("rvv_state.zig");
    for ([_]usize{ 0, 1, 2 }) |current| for ([_]usize{ 0, 1, 2 }) |next| for ([_]usize{ 0, 16 }) |inherit| {
        const decoded = rvv.decode(current | (next << 2) | inherit).?;
        try std.testing.expectEqual(@as(u2, @intCast(current)), @intFromEnum(decoded.current));
        try std.testing.expectEqual(@as(u2, @intCast(next)), @intFromEnum(decoded.next));
        try std.testing.expectEqual(inherit != 0, decoded.inherit);
        const expected: m.Truth = switch (current) {
            0 => .unknown,
            1 => .no,
            2 => .yes,
            else => unreachable,
        };
        try std.testing.expectEqual(expected, rvv.permission(decoded));
    };
    for ([_]usize{ 3, 12, 15, 32, 0xffff, std.math.maxInt(usize) }) |invalid| {
        try std.testing.expect(rvv.decode(invalid) == null);
    }
}

test "RVV state probe rejects unsupported platforms without granting permission" {
    const builtin = @import("builtin");
    if (builtin.cpu.arch == .riscv64 and builtin.os.tag == .linux) return error.SkipZigTest;
    const observed = @import("rvv_state.zig").probe(std.testing.io);
    try std.testing.expectEqual(m.Truth.unknown, observed.isa);
    try std.testing.expectEqual(m.Truth.unknown, observed.permission);
    try std.testing.expect(observed.control == null);
    try std.testing.expectEqual(m.ProbeFailure{ .stage = .platform, .reason = .unsupported_platform }, observed.state_failure.?);
}

test "RVV hardware queries reject unknown keys and stale ELF negatives" {
    const rvv = @import("rvv_state.zig");
    const hw = @import("rvv_hwprobe.zig");
    try std.testing.expectEqual(m.Truth.yes, hw.decode(0, 4, 4));
    try std.testing.expectEqual(m.Truth.no, hw.decode(0, 4, 3));
    try std.testing.expectEqual(m.Truth.unknown, hw.decode(0, -1, 4));
    try std.testing.expectEqual(m.Truth.unknown, hw.decode(1, 4, 4));
    try std.testing.expectEqual(m.Truth.unknown, hw.decode(std.math.maxInt(usize), 4, 4));
    try std.testing.expectEqual(m.Truth.unknown, rvv.usableIsa(.unknown, .no));
    try std.testing.expectEqual(m.Truth.yes, rvv.usableIsa(.unknown, .yes));
    try std.testing.expectEqual(m.Truth.no, rvv.usableIsa(.no, .yes));
    try std.testing.expectEqual(m.Truth.yes, rvv.usableIsa(.yes, .no));
}

test "RVV thread candidates require independent ISA and current permission" {
    const features = @import("rvv_features.zig").standard;
    const candidate_rvv: m.Candidate = .{ .profile = .riscv_v, .arch = .riscv64, .os = .linux, .abi = .musl, .need = features, .need_rvv = true, .scope = .thread };
    var current: m.Evidence = .{ .arch = .riscv64, .os = .linux, .abi = .musl, .yes = features, .known = features, .scope = .thread, .rvv_control = 2 | 4 | 16 };
    try std.testing.expectEqual(m.Reason.probe_unknown, m.eligible(candidate_rvv, current, .{}));
    current.rvv = .no;
    try std.testing.expectEqual(m.Reason.os_state_missing, m.eligible(candidate_rvv, current, .{}));
    current.rvv = .yes;
    try std.testing.expectEqual(m.Reason.eligible, m.eligible(candidate_rvv, current, .{}));
    current.yes.removeFeature(@intFromEnum(std.Target.riscv.Feature.v));
    try std.testing.expectEqual(m.Reason.isa_missing, m.eligible(candidate_rvv, current, .{}));
    current.yes = features;
    current.scope = .process;
    try std.testing.expectEqual(m.Reason.scope_mismatch, m.eligible(candidate_rvv, current, .{}));
}

test "explain writes precise probe failure stage without changing the selected entry" {
    const Explanation = @import("diagnostic.zig").Explanation(1);
    const report: Explanation = .{ .kernel = "test", .mode = .runtime, .target = "x86_64-linux-musl", .length = 9, .manifest_id = "test", .compiled = .{ .base, .x86_v3 }, .reasons = .{.probe_unknown}, .selected = .base, .probe_source = "baseline", .probe_failure = .{ .stage = .cpuinfo, .reason = .incomplete_data } };
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try report.write(&output.writer);
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, output.written(), .{});
    defer parsed.deinit();
    const failure = parsed.value.object.get("probe_failure").?.object;
    try std.testing.expectEqualStrings("cpuinfo", failure.get("stage").?.string);
    try std.testing.expectEqualStrings("incomplete_data", failure.get("reason").?.string);
    try std.testing.expectEqualStrings("base", parsed.value.object.get("selected").?.string);
}

fn auxv(comptime tags: anytype) [tags.len * 16]u8 {
    var bytes: [tags.len * 16]u8 = undefined;
    inline for (tags, 0..) |pair, i| {
        std.mem.writeInt(u64, bytes[i * 16 ..][0..8], pair[0], .little);
        std.mem.writeInt(u64, bytes[i * 16 + 8 ..][0..8], pair[1], .little);
    }
    return bytes;
}

test "ARM auxv publishes complete independent tags and replaces old observations" {
    const full = auxv(.{ .{ std.elf.AT_HWCAP, @as(u64, 0x18 | (1 << 7)) }, .{ std.elf.AT_HWCAP2, @as(u64, 1 << 13) }, .{ std.elf.AT_NULL, @as(u64, 0) } });
    var evidence: m.Evidence = .{ .arch = .aarch64, .os = .linux, .abi = .musl };
    try @import("arm_auxv.zig").apply(&full, &evidence);
    try std.testing.expectEqual(m.Scope.process, evidence.scope);
    try std.testing.expect(evidence.failure == null);
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.yes, .aes));
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.yes, .crc));
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.yes, .i8mm));
    const absent = auxv(.{ .{ std.elf.AT_HWCAP, @as(u64, 0) }, .{ std.elf.AT_HWCAP2, @as(u64, 0) }, .{ std.elf.AT_NULL, @as(u64, 0) } });
    try @import("arm_auxv.zig").apply(&absent, &evidence);
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.yes, .aes));
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.yes, .i8mm));
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.known, .i8mm));
}

test "ARM auxv missing one tag preserves the other confirmed capabilities" {
    const primary = auxv(.{ .{ std.elf.AT_HWCAP, @as(u64, 0x18) }, .{ std.elf.AT_NULL, @as(u64, 0) } });
    var evidence: m.Evidence = .{ .arch = .aarch64, .os = .linux, .abi = .musl };
    try @import("arm_auxv.zig").apply(&primary, &evidence);
    try std.testing.expectEqual(m.Scope.process, evidence.scope);
    try std.testing.expectEqual(@as(m.ProbeFailure, .{ .stage = .auxv, .reason = .incomplete_data }), evidence.failure.?);
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.yes, .aes));
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.known, .i8mm));
    const secondary = auxv(.{ .{ std.elf.AT_HWCAP2, @as(u64, 1 << 13) }, .{ std.elf.AT_NULL, @as(u64, 0) } });
    evidence = .{ .arch = .aarch64, .os = .linux, .abi = .musl };
    try @import("arm_auxv.zig").apply(&secondary, &evidence);
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.yes, .i8mm));
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.known, .aes));
    try std.testing.expect(evidence.failure != null);
    try @import("arm_auxv.zig").apply(&primary, &evidence);
    try std.testing.expect(std.Target.aarch64.featureSetHas(evidence.yes, .aes));
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.known, .i8mm));
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.yes, .i8mm));
}

test "ARM auxv rejects malformed records without granting any observed ISA" {
    const valid = auxv(.{ .{ std.elf.AT_HWCAP, @as(u64, 0x18) }, .{ std.elf.AT_NULL, @as(u64, 0) } });
    const duplicate = auxv(.{ .{ std.elf.AT_HWCAP, @as(u64, 0x18) }, .{ std.elf.AT_HWCAP, @as(u64, 0x18) }, .{ std.elf.AT_NULL, @as(u64, 0) } });
    var evidence: m.Evidence = .{ .arch = .aarch64, .os = .linux, .abi = .musl };
    try std.testing.expectError(error.InvalidAuxv, @import("arm_auxv.zig").apply(valid[0 .. valid.len - 1], &evidence));
    try std.testing.expectError(error.IncompleteAuxv, @import("arm_auxv.zig").apply(valid[0..16], &evidence));
    try std.testing.expectError(error.InvalidAuxv, @import("arm_auxv.zig").apply(&duplicate, &evidence));
    try std.testing.expectError(error.IncompleteAuxv, @import("arm_auxv.zig").apply(&.{}, &evidence));
    try std.testing.expectEqual(m.Scope.unknown, evidence.scope);
    try std.testing.expect(!std.Target.aarch64.featureSetHas(evidence.yes, .aes));
}

test "ARM AES and PMULL require independent affirmative capability facts" {
    const rules = @import("feature_rules.zig");
    const truths = [_]m.Truth{ .unknown, .no, .yes };
    const expected = [_][3]m.Truth{ .{ .unknown, .no, .unknown }, .{ .no, .no, .no }, .{ .unknown, .no, .yes } };
    for (truths, 0..) |a, i| for (truths, 0..) |b, j| try std.testing.expectEqual(expected[i][j], rules.conjunction(a, b));
    for (rules.arm) |rule| if (rule.feature == .aes) {
        try std.testing.expect(!rules.armBits(rule, 0));
        try std.testing.expect(!rules.armBits(rule, 1 << 3));
        try std.testing.expect(!rules.armBits(rule, 1 << 4));
        try std.testing.expect(rules.armBits(rule, (1 << 3) | (1 << 4)));
        try std.testing.expect(!rules.armBits(rule, 1 << 7));
    } else if (rule.feature == .crc) {
        try std.testing.expect(rules.armBits(rule, 1 << 7));
        try std.testing.expect(!rules.armBits(rule, (1 << 3) | (1 << 4)));
    };
}

test "selector never activates removed capabilities across exhaustive small feature sets" {
    const requirements = [_]m.Features{ std.Target.x86.featureSet(&.{.avx512f}), std.Target.x86.featureSet(&.{.avx2}), std.Target.x86.featureSet(&.{.pclmul}) };
    const candidates = [_]m.Candidate{ candidate(.x86_v4, requirements[0], 4, 12), candidate(.x86_v3, requirements[1], 2, 8), candidate(.x86_pclmul, requirements[2], 1, 4) };
    for (0..8) |bits| {
        var features: m.Features = .empty;
        for (requirements, 0..) |need, i| if (bits & (@as(usize, 1) << @as(u3, @intCast(i))) != 0) {
            features.addFeatureSet(need);
        };
        for ([_]m.Pick{ .planned, .available }) |pick| {
            const selected = try selector.select(3, candidates, host(features), .{ .pick = pick });
            for (0..32) |len| if (selected.at(len)) |index| {
                try std.testing.expect(m.subset(candidates[index].need, features));
                try std.testing.expect(len >= candidates[index].requires_len);
                if (pick == .planned) try std.testing.expect(len >= candidates[index].prefer_from.?);
            };
        }
    }
}

test "zero candidates and maximum usize boundary" {
    const empty = try selector.select(0, .{}, host(.empty), .{});
    try std.testing.expect(empty.at(std.math.maxInt(usize)) == null);
    try std.testing.expectError(error.UnavailableProfile, selector.select(0, .{}, host(.empty), .{ .require = .x86_v3 }));
    const selected = try selector.select(1, .{candidate(.x86_v3, .empty, 0, std.math.maxInt(usize))}, host(.empty), .{});
    try std.testing.expect(selected.at(std.math.maxInt(usize) - 1) == null);
    try std.testing.expectEqual(@as(?usize, 0), selected.at(std.math.maxInt(usize)));
}

test {
    _ = @import("cpuinfo_tests.zig");
}
