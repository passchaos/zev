const std = @import("std");
const m = @import("model.zig");
const selector = @import("selector.zig");
const probe = @import("probe.zig");
const cpuinfo = @import("cpuinfo.zig");

test "real probe snapshots are copyable and edited seals are rejected" {
    const real = probe.probe(std.testing.io);
    const copy = real;
    _ = try probe.inspect(copy);
    var edited = real;
    edited._seal ^= 1;
    try std.testing.expectError(error.InvalidHost, probe.inspect(edited));
}

test "real thread hosts seal owner and scope without promoting synthetic facts" {
    const real = probe.probeThread(std.testing.io);
    const copy = real;
    _ = try probe.inspectThread(copy);
    var edited = real;
    edited._owner.id ^= 1;
    try std.testing.expectError(error.InvalidHost, probe.inspectThread(edited));
    edited = real;
    edited._owner.native ^= 1;
    try std.testing.expectError(error.InvalidHost, probe.inspectThread(edited));
    edited = real;
    edited._evidence.scope = if (real._evidence.scope == .thread) .process else .thread;
    try std.testing.expectError(error.InvalidHost, probe.inspectThread(edited));
    edited = real;
    edited._evidence.rvv = if (real._evidence.rvv == .yes) .no else .yes;
    try std.testing.expectError(error.InvalidHost, probe.inspectThread(edited));
    edited = real;
    edited._evidence.rvv_control = if (real._evidence.rvv_control == null) 2 else null;
    try std.testing.expectError(error.InvalidHost, probe.inspectThread(edited));
    try real._owner.check();
}

test "thread identity rejects foreign hosts and never reuses exited thread keys" {
    const identity = @import("thread_identity.zig");
    const parent = identity.capture();
    const host_snapshot = probe.probeThread(std.testing.io);
    const Worker = struct {
        fn run(old: identity.Key, foreign: probe.ThreadHost, result: *identity.Key) void {
            std.testing.expectError(error.WrongThread, old.check()) catch @panic("foreign owner accepted");
            std.testing.expectError(error.WrongThread, probe.inspectThread(foreign)) catch @panic("foreign Host accepted");
            result.* = identity.capture();
            result.checkCold() catch @panic("own identity rejected");
        }
    };
    var last = parent;
    for (0..32) |_| {
        var current: identity.Key = undefined;
        const worker = try std.Thread.spawn(.{}, Worker.run, .{ last, host_snapshot, &current });
        worker.join();
        try std.testing.expect(current.id > last.id);
        try std.testing.expectError(error.WrongThread, current.check());
        last = current;
    }
    try parent.checkCold();
}

test "cpuinfo parser consumes newlines and intersects all CPU records including vpclmulqdq" {
    var reader = std.Io.Reader.fixed("processor : 0\nflags : avx avx2 bmi1 sse4_2 pclmulqdq vpclmulqdq\n\nprocessor : 1\nflags : avx bmi1 sse4_2 pclmulqdq");
    var common = std.Target.x86.featureSet(&.{ .avx, .avx2, .bmi, .sse4_2, .crc32, .pclmul, .vpclmulqdq });
    try std.testing.expectEqual(@as(usize, 2), try cpuinfo.intersectCpuFlags(&reader, &common, "0-1"));
    try std.testing.expect(std.Target.x86.featureSetHas(common, .avx));
    try std.testing.expect(!std.Target.x86.featureSetHas(common, .avx2));
    try std.testing.expect(std.Target.x86.featureSetHas(common, .pclmul));
    try std.testing.expect(!std.Target.x86.featureSetHas(common, .vpclmulqdq));
    try std.testing.expect(std.Target.x86.featureSetHas(common, .bmi));
    try std.testing.expect(std.Target.x86.featureSetHas(common, .crc32));
    try std.testing.expect((try reader.takeDelimiter('\n')) == null);
}

test "x86_vpclmul requires AVX OS state and falls back cleanly to x86_pclmul" {
    const vpclmul_need = std.Target.x86.featureSet(&.{ .sse4_2, .pclmul, .xsave, .avx, .avx2, .vpclmulqdq });
    const pclmul_need = std.Target.x86.featureSet(&.{.pclmul});
    const candidates = [_]m.Candidate{
        .{ .profile = .x86_vpclmul, .arch = .x86_64, .os = .linux, .abi = .musl, .need = vpclmul_need, .need_xsave = true, .need_avx = true, .requires_len = 128, .prefer_from = 128 },
        .{ .profile = .x86_pclmul, .arch = .x86_64, .os = .linux, .abi = .musl, .need = pclmul_need, .requires_len = 128, .prefer_from = 128 },
    };
    var h: m.Evidence = .{ .arch = .x86_64, .os = .linux, .abi = .musl, .yes = vpclmul_need, .known = vpclmul_need, .scope = .process, .xsave = .yes, .avx = .yes };
    const full = try selector.select(2, candidates, h, .{ .pick = .available });
    try std.testing.expect(full.at(127) == null);
    try std.testing.expectEqual(@as(?usize, 0), full.at(128));
    h.avx = .no;
    const no_os_avx = try selector.select(2, candidates, h, .{ .pick = .available });
    try std.testing.expectEqual(m.Reason.os_state_missing, no_os_avx.reasons[0]);
    try std.testing.expectEqual(@as(?usize, 1), no_os_avx.at(128));
    h.avx = .yes;
    h.yes.removeFeature(@intFromEnum(std.Target.x86.Feature.vpclmulqdq));
    const no_vpclmul = try selector.select(2, candidates, h, .{ .pick = .available });
    try std.testing.expectEqual(m.Reason.isa_missing, no_vpclmul.reasons[0]);
    try std.testing.expectEqual(@as(?usize, 1), no_vpclmul.at(128));
}

test "cpuinfo parser reports missing and malformed CPU flag records" {
    var empty = std.Io.Reader.fixed("processor : 0\n\n");
    var common: m.Features = .empty;
    try std.testing.expectError(error.InvalidCpuInfo, cpuinfo.intersectCpuFlags(&empty, &common, null));
    var malformed = std.Io.Reader.fixed("flags avx\n");
    try std.testing.expectError(error.InvalidCpuInfo, cpuinfo.intersectCpuFlags(&malformed, &common, null));
}

test "cpuinfo parser rejects an incomplete CPU after a complete record" {
    var reader = std.Io.Reader.fixed("processor : 0\nflags : avx2\n\nprocessor : 1\nmodel name : missing flags\n");
    var common = std.Target.x86.featureSet(&.{.avx2});
    try std.testing.expectError(error.InvalidCpuInfo, cpuinfo.intersectCpuFlags(&reader, &common, null));
}

test "cpuinfo parser requires one flags line for each unique processor" {
    const inputs = [_][]const u8{
        "flags : avx2\n",
        "processor : 0\nflags : avx2\nflags : avx2\n",
        "processor : 0\nflags : avx2\n\nprocessor : 0\nflags : avx2\n",
        "processor : 1\nflags : avx2\n\nprocessor : 0\nflags : avx2\n",
        "processor : invalid\nflags : avx2\n",
        "processor : 0\nmodel name : no flags\n\nprocessor : 1\nflags : avx2\n",
    };
    for (inputs) |input| {
        var reader = std.Io.Reader.fixed(input);
        var common = std.Target.x86.featureSet(&.{.avx2});
        try std.testing.expectError(error.InvalidCpuInfo, cpuinfo.intersectCpuFlags(&reader, &common, null));
    }
}

test "cpuinfo parser matches sparse online ranges and removes missing capabilities" {
    var reader = std.Io.Reader.fixed("\nprocessor\t: 0\nflags\t: avx avx2\n\n\nprocessor : 2\nflags : avx\n\nprocessor : 3\nflags : \n");
    var common = std.Target.x86.featureSet(&.{ .avx, .avx2 });
    try std.testing.expectEqual(@as(usize, 3), try cpuinfo.intersectCpuFlags(&reader, &common, " 0,2-3\n"));
    try std.testing.expect(!std.Target.x86.featureSetHas(common, .avx));
    try std.testing.expect(!std.Target.x86.featureSetHas(common, .avx2));
}

test "cpuinfo parser rejects missing extra and different online CPU records" {
    const inputs = [_][]const u8{
        "processor : 0\nflags : avx2\n",
        "processor : 0\nflags : avx2\n\nprocessor : 2\nflags : avx2\n",
        "processor : 0\nflags : avx2\n\nprocessor : 1\nflags : avx2\n",
        "processor : 1\nflags : avx2\n",
        "",
    };
    const online = [_][]const u8{ "0-1", "0-2", "0", "0", "0" };
    for (inputs, online) |input, cpus| {
        var reader = std.Io.Reader.fixed(input);
        var common = std.Target.x86.featureSet(&.{.avx2});
        try std.testing.expectError(error.IncompleteCpuSnapshot, cpuinfo.intersectCpuFlags(&reader, &common, cpus));
    }
}

test "cpuinfo parser rejects malformed overlapping and repeated online ranges" {
    const inputs = [_][]const u8{ "0,", "0,,1", "0-", "-0", "+0", "0x0", "0,2-1", "0-1,1", "0-1,0", "0-0,0" };
    for (inputs) |cpus| {
        var reader = std.Io.Reader.fixed("processor : 0\nflags : avx2\n\nprocessor : 1\nflags : avx2\n");
        var common = std.Target.x86.featureSet(&.{.avx2});
        try std.testing.expectError(error.InvalidCpuInfo, cpuinfo.intersectCpuFlags(&reader, &common, cpus));
    }
}
