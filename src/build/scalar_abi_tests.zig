const std = @import("std");
const kernels = @import("kernels.zig");

const cases = .{ .{ .profile = .x86_v3 }, .{ .profile = .arm_i8mm } };

fn entry(comptime F: type) @TypeOf(.{ .signature = F, .cases = cases }) {
    return .{ .signature = F, .cases = cases };
}

pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    const dep = b.allocator.create(std.Build.Dependency) catch @panic("OOM");
    dep.* = .{ .builder = b };
    var query = target.query;
    query.cpu_model = .baseline;
    query.cpu_features_add = .empty;
    query.cpu_features_sub = .empty;
    const baseline = b.resolveTargetQuery(query);
    const run = b.step("test-scalar-abi", "Verify all scalar and slice ABI types across generated object boundaries");
    const compile = b.step("test-scalar-abi-compile", "Compile and link the complete scalar ABI matrix for a target");
    const artifacts = b.step("scalar-abi-artifacts", "Install scalar ABI matrix test artifacts for target execution");
    for ([_]std.Build.ResolvedTarget{ target, baseline }, 0..) |resolved, index| {
        const generated = kernels.addKernels(b, dep, .{
            .name = b.fmt("scalar-abi-{d}", .{index}),
            .source = b.path("tests/abi/kernels.zig"),
            .target = resolved,
            .optimize = optimize,
            .observe_calls = true,
        }, .{
            .u8Value = entry(fn (u8, []const u8, []u8) u8),
            .i8Value = entry(fn (i8, []const i8, []i8) i8),
            .u16Value = entry(fn (u16, []const u16, []u16) u16),
            .i16Value = entry(fn (i16, []const i16, []i16) i16),
            .u32Value = entry(fn (u32, []const u32, []u32) u32),
            .i32Value = entry(fn (i32, []const i32, []i32) i32),
            .u64Value = entry(fn (u64, []const u64, []u64) u64),
            .i64Value = entry(fn (i64, []const i64, []i64) i64),
            .usizeValue = entry(fn (usize, []const usize, []usize) usize),
            .isizeValue = entry(fn (isize, []const isize, []isize) isize),
            .f32Value = entry(fn (f32, []const f32, []f32) f32),
            .f64Value = entry(fn (f64, []const f64, []f64) f64),
            .integerRegisters = entry(fn (u8, i8, u16, i16, u32, i32, u64, i64, usize, isize) u64),
            .floatingRegisters = entry(fn (f32, f64, f32, f64, f32, f64, f32, f64, f32, f64) f64),
            .mixedRegisters = entry(fn (u8, f32, u64, f64, i16, f32, usize, f64, i64, f32, u32, f64) u64),
            .noResult = entry(fn ([]u64, u64) void),
            .interleavedSlices = entry(fn (u8, []const f32, f64, []u16, i64, []f64) f32),
        });
        const tests = b.addTest(.{ .name = b.fmt("zev-scalar-abi-{d}", .{index}), .root_module = b.createModule(.{
            .root_source_file = b.path("tests/abi/consumer.zig"),
            .target = resolved,
            .optimize = optimize,
            .imports = &.{.{ .name = "scalar", .module = generated }},
        }) });
        run.dependOn(&b.addRunArtifact(tests).step);
        compile.dependOn(&tests.step);
        artifacts.dependOn(&b.addInstallArtifact(tests, .{}).step);
    }
}
