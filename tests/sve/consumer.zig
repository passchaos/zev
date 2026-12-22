const std = @import("std");
const kernels = @import("sve_count");

pub fn main(init: std.process.Init) !void {
    // This protected-page fixture links libc, which owns startup auxv.
    // Zig's internal elf_aux_maybe is not initialized on this startup path.
    const hwcap = std.c.getauxval(std.elf.AT_HWCAP);
    const has_sve = hwcap & (1 << 22) != 0;
    const has_fp16 = hwcap & ((1 << 9) | (1 << 10)) == (1 << 9) | (1 << 10);
    const host = kernels.probe(init.io);
    const evidence = host._evidence;
    if (evidence.source != .hwcap or evidence.scope != .process) return error.MissingRealHwcaps;
    if (has_sve) {
        const result = std.os.linux.prctl(@intFromEnum(std.os.linux.PR.SVE_GET_VL), 0, 0, 0, 0);
        const bytes = result & std.os.linux.PR.SVE_VL_LEN_MASK;
        if (evidence.sve != .yes or @as(usize, evidence.sve_vector_bytes orelse 0) != bytes) return error.IncorrectVectorState;
    } else if (evidence.sve != .no or evidence.sve_vector_bytes != null) return error.FalseVectorPermission;
    const available = try kernels.resolveWith(host, .{ .pick = .available });
    const planned = try kernels.resolveWith(host, .{});
    const selected = available.explain(.countStarts, 1025).selected;
    const usable = has_sve and has_fp16;
    if ((selected == .arm_sve) != usable) return error.IncorrectAdmission;
    const required: ?kernels.Plan = if (usable)
        try kernels.resolveWith(host, .{ .require = .{ .countStarts = .arm_sve } })
    else blk: {
        if (kernels.resolveWith(host, .{ .require = .{ .countStarts = .arm_sve } })) |_| return error.UnsafeForcedProfile else |err| {
            if (err != error.UnavailableProfile) return err;
        }
        break :blk null;
    };
    var input: [1041]u8 = undefined;
    for (&input, 0..) |*byte, i| byte.* = @truncate(i * 73 + 11);
    var inputs: usize = 0;
    for (0..16) |offset| for (0..1026) |length| {
        const bytes = input[offset..][0..length];
        var expected: usize = 0;
        for (bytes) |byte| expected += @intFromBool(byte < 128 or byte >= 192);
        if (available.countStarts(bytes) != expected or planned.countStarts(bytes) != expected) return error.IncorrectCount;
        if (required) |forced| if (forced.countStarts(bytes) != expected) return error.IncorrectRequiredCount;
        if (planned.explain(.countStarts, length).selected != .base) return error.UnplannedPromotion;
        inputs += 1;
    };
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 3, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    if (std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }) != 0) return error.ProtectFailed;
    const writable = mapping[page..][0..page];
    @memset(writable, 0x41);
    const tail_limit: usize = @as(usize, evidence.sve_vector_bytes orelse 16) * 2;
    for (0..tail_limit + 1) |length| {
        if (available.countStarts(writable[page - length ..]) != length) return error.IncorrectProtectedTail;
    }
    if (available.countStarts(mapping[0..0]) != 0) return error.EmptySliceAccess;
    const before = kernels.observed(.countStarts, selected);
    _ = available.countStarts(input[0..1025]);
    if (kernels.observed(.countStarts, selected) != before + 1) return error.WrongObservedEntry;
    const report = available.explain(.countStarts, 1025);
    if (report.sve_vector_bytes != evidence.sve_vector_bytes) return error.IncorrectVectorExplanation;
    // Only this test changes VL. The library never changes thread vector state.
    // Reuse the original Plan so a cached VL stride would fail these checks.
    var vl_changes: usize = 0;
    if (usable) {
        const original: usize = evidence.sve_vector_bytes.?;
        var current = original;
        for ([_]usize{ 16, 32, original }) |requested| {
            const changed = std.os.linux.prctl(@intFromEnum(std.os.linux.PR.SVE_SET_VL), requested, 0, 0, 0);
            if (changed > std.math.maxInt(isize)) return error.ChangeVectorLengthFailed;
            const actual = changed & std.os.linux.PR.SVE_VL_LEN_MASK;
            if (actual < 16 or actual > requested or actual % 16 != 0) return error.InvalidChangedVectorLength;
            vl_changes += @intFromBool(actual != current);
            current = actual;
            const fresh = kernels.probe(init.io);
            if (@as(usize, fresh._evidence.sve_vector_bytes orelse 0) != actual) return error.StaleProbeVectorLength;
            for (0..actual * 2 + 1) |length| {
                const bytes = input[0..length];
                var expected: usize = 0;
                for (bytes) |byte| expected += @intFromBool(byte < 128 or byte >= 192);
                if (available.countStarts(bytes) != expected) return error.CachedVectorLengthStride;
                if (available.countStarts(writable[page - length ..]) != length) return error.ChangedProtectedTail;
            }
            if (available.explain(.countStarts, 1025).sve_vector_bytes != evidence.sve_vector_bytes) return error.ModifiedSnapshotDiagnostic;
        }
        if (current != original) return error.VectorLengthNotRestored;
    }
    std.debug.print("sve execution hwcap=0x{x} vl_bytes={d} selected={s} inputs={d} protected_tails={d} vl_changes={d} calls=1 backend={s} id={s}\n", .{ hwcap, evidence.sve_vector_bytes orelse 0, @tagName(selected), inputs, tail_limit + 1, vl_changes, report.backend, kernels.build_id });
}
