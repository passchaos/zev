const std = @import("std");
const builtin = @import("builtin");
const metadata = @import("metadata");
const bytes = @import("bytes");

pub fn main(init: std.process.Init) !void {
    const meta_plan = try metadata.resolve(init.io, .{ .pick = .available });
    const meta_report = meta_plan.explain(.backendTag, 0);
    const actual: std.builtin.CompilerBackend = @enumFromInt(meta_plan.backendTag());
    if (!std.mem.eql(u8, @tagName(actual), meta_report.backend)) return error.WrongObjectBackendReport;
    const denied_meta = try metadata.resolve(init.io, .{ .deny = std.EnumSet(metadata.Profile).initFull() });
    if (denied_meta.backendTag() != @intFromEnum(builtin.zig_backend)) return error.WrongConsumerBackend;
    if (meta_report.selected != .base) {
        if (std.mem.eql(u8, metadata.Manifest.object_backend, "llvm") and actual != .stage2_llvm) return error.WrongRequestedLLVM;
        if (std.mem.eql(u8, metadata.Manifest.object_backend, "self_hosted") and actual == .stage2_llvm) return error.WrongRequestedSelfHosted;
    }
    var report_json: std.Io.Writer.Allocating = .init(init.gpa);
    defer report_json.deinit();
    try meta_report.write(&report_json.writer);
    if (std.mem.indexOf(u8, report_json.written(), "\"backend\"") == null or std.mem.indexOf(u8, report_json.written(), "\"zig_version\"") == null) return error.MissingCompilerMetadata;
    const available = try bytes.resolve(init.io, .{ .pick = .available });
    const denied = try bytes.resolve(init.io, .{ .deny = std.EnumSet(bytes.Profile).initFull() });
    var input: [80]u8 = undefined;
    for (&input, 0..) |*value, index| value.* = @truncate(index * 73 + 11);
    for (0..8) |offset| for (0..66) |length| {
        var output: [68]u8 = @splat(0xcc);
        const source = input[offset..][0..length];
        const selected = available.explain(.mapBytes, length).selected;
        const before = bytes.observed(.mapBytes, selected);
        if (available.mapBytes(source, output[1..][0..length]) != length) return error.WrongLength;
        if (bytes.observed(.mapBytes, selected) != before + 1) return error.WrongObservedEntry;
        for (source, 0..) |value, index| if (output[index + 1] != "0123456789abcdef"[value & 15]) return error.WrongByte;
        if (output[0] != 0xcc or output[length + 1] != 0xcc) return error.WrongSentinel;
        if (denied.mapBytes(source, output[1..][0..length]) != length) return error.WrongBaselineLength;
        for (source, 0..) |value, index| if (output[index + 1] != "0123456789abcdef"[value & 15]) return error.WrongBaselineByte;
    };
    const bytes_report = available.explain(.mapBytes, 65);
    if (bytes_report.selected != .base and !std.mem.eql(u8, bytes_report.backend, "stage2_llvm")) return error.WrongDirectInstructionBackend;
    std.debug.print("object_backend requested={s} actual={s} selected={s} id={s} manifest={s}\n", .{ metadata.Manifest.object_backend, meta_report.backend, @tagName(meta_report.selected), metadata.build_id, metadata.manifest_id });
    std.debug.print("packed selected={s} backend={s} inputs=528 id={s}\n", .{ @tagName(bytes_report.selected), bytes_report.backend, bytes.build_id });
}
