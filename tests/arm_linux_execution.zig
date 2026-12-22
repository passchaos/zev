const std = @import("std");
const kernels = @import("arm_linux");

pub fn main(init: std.process.Init) !void {
    const host = kernels.probe(init.io);
    const hwcap = std.os.linux.getauxval(std.elf.AT_HWCAP);
    const hwcap2 = std.os.linux.getauxval(std.elf.AT_HWCAP2);
    // Compare the sealed real probe's facts with the independently initialized
    // guest auxv. No synthetic evidence is used to construct executable plans.
    const evidence = host._evidence;
    if (evidence.failure != null) return error.IncompleteHwcapsProbe;
    if (evidence.source != .hwcap or evidence.scope != .process) return error.MissingProcessHwcaps;
    const aes = @intFromEnum(std.Target.aarch64.Feature.aes);
    const crc = @intFromEnum(std.Target.aarch64.Feature.crc);
    const i8mm = @intFromEnum(std.Target.aarch64.Feature.i8mm);
    const dot = @intFromEnum(std.Target.aarch64.Feature.dotprod);
    if (!evidence.known.isEnabled(aes) or !evidence.known.isEnabled(crc) or !evidence.known.isEnabled(i8mm) or !evidence.known.isEnabled(dot)) return error.UnknownHwcaps;
    if (evidence.yes.isEnabled(aes) != (hwcap & 0x18 == 0x18) or evidence.yes.isEnabled(crc) != (hwcap & (1 << 7) != 0) or evidence.yes.isEnabled(dot) != (hwcap & (1 << 20) != 0) or evidence.yes.isEnabled(i8mm) != (hwcap2 & (1 << 13) != 0)) return error.HwcapsDisagreeWithAuxv;
    const available = try kernels.resolveWith(host, .{ .pick = .available });
    const baseline = try kernels.resolveWith(host, .{});
    var bytes: [529]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @truncate(i * 73 + 11);
    var inputs: usize = 0;
    for (0..8) |offset| for (0..514) |length| {
        const input = bytes[offset..][0..length];
        const ieee = std.hash.crc.Crc32IsoHdlc.hash(input);
        const castagnoli = std.hash.crc.Crc32Iscsi.hash(input);
        if (available.ieee(0, input) != ieee or baseline.ieee(0, input) != ieee or available.castagnoli(0, input) != castagnoli or baseline.castagnoli(0, input) != castagnoli) return error.IncorrectCrc;
        const split = input.len / 2;
        if (available.ieee(available.ieee(0, input[0..split]), input[split..]) != ieee or available.castagnoli(available.castagnoli(0, input[0..split]), input[split..]) != castagnoli) return error.IncorrectIncremental;
        if (length < 128 and available.explain(.ieee, length).selected != .base) return error.UnsafeShortRoute;
        if (baseline.explain(.ieee, length).selected != .base or baseline.explain(.castagnoli, length).selected != .base) return error.UnplannedPromotion;
        inputs += 1;
    };
    inline for (.{ kernels.Kernel.ieee, kernels.Kernel.castagnoli }) |kernel| {
        const report = available.explain(kernel, 513);
        const before = kernels.observed(kernel, report.selected);
        _ = switch (kernel) {
            .ieee => available.ieee(0, bytes[0..513]),
            .castagnoli => available.castagnoli(0, bytes[0..513]),
        };
        if (kernels.observed(kernel, report.selected) != before + 1) return error.WrongObservedEntry;
        std.debug.print("arm_linux kernel={s} selected={s} source={s} backend={s} calls=1 inputs={d} id={s}\n", .{ @tagName(kernel), @tagName(report.selected), report.probe_source, report.backend, inputs, kernels.build_id });
    }
    std.debug.print("arm_linux hwcap=0x{x} hwcap2=0x{x} scope=process inputs={d} id={s}\n", .{ hwcap, hwcap2, inputs, kernels.build_id });
}
