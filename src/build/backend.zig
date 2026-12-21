const std = @import("std");
const m = @import("../dispatch/model.zig");
const text = @import("text.zig");

/// Applies to independently compiled specialized objects. The baseline is
/// compiled with the consuming artifact's backend.
pub const Choice = enum { default, llvm, self_hosted };

pub fn apply(object: *std.Build.Step.Compile, choice: Choice) void {
    object.use_llvm = switch (choice) {
        .default => null,
        .llvm => true,
        .self_hosted => false,
    };
}

fn symbol(b: *std.Build, instance: []const u8, profile: m.Profile) []const u8 {
    return b.fmt("zev_backend_abi1_{s}_{s}", .{ instance[0..24], @tagName(profile) });
}

/// Read-only data records the compiler's actual choice, even for .default.
/// Reading it never executes the specialized object's instructions.
pub fn emitObject(out: *text.Text, instance: []const u8, profile: m.Profile) void {
    out.add("const backend_tag: u32 = @intFromEnum(@import(\"builtin\").zig_backend);\n");
    out.print("comptime {{ @export(&backend_tag, .{{ .name = {s} }}); }}\n", .{text.quoted(out.b, symbol(out.b, instance, profile))});
}

pub fn emitPlan(out: *text.Text, instance: []const u8, entries: anytype, runtime: bool) void {
    out.add("pub fn backendFor(profile: Profile) []const u8 { return switch (profile) {\n.base => @tagName(@import(\"builtin\").zig_backend),\n");
    if (runtime) {
        var emitted: std.EnumSet(m.Profile) = .empty;
        for (entries) |entry| for (entry.cases.items) |variant| {
            if (emitted.contains(variant.profile)) continue;
            emitted.insert(variant.profile);
            out.print(".{s} => @tagName(@as(std.builtin.CompilerBackend, @enumFromInt(@extern(*const u32, .{{ .name = {s} }}).*))),\n", .{ @tagName(variant.profile), text.quoted(out.b, symbol(out.b, instance, variant.profile)) });
        };
    }
    out.add("else => \"not_built\", }; }\n");
}
