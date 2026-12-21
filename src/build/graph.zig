const std = @import("std");

/// Clone each source module once per target graph, preserving shared identity and cycles.
pub const Graph = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    reuse: bool = false,
    copies: std.AutoHashMapUnmanaged(*std.Build.Module, *std.Build.Module) = .empty,

    fn reusable(self: *@This(), original: *std.Build.Module, seen: *std.AutoHashMapUnmanaged(*std.Build.Module, void)) bool {
        if (seen.contains(original)) return true;
        seen.put(self.b.allocator, original, {}) catch @panic("OOM");
        if (original.resolved_target) |target| if (!equivalent(target.result, self.target.result)) return false;
        if (original.optimize) |optimize| if (optimize != self.optimize) return false;
        var imports = original.import_table.iterator();
        while (imports.next()) |entry| if (!self.reusable(entry.value_ptr.*, seen)) return false;
        return true;
    }

    pub fn clone(self: *@This(), original: *std.Build.Module) *std.Build.Module {
        if (self.reuse) {
            var seen: std.AutoHashMapUnmanaged(*std.Build.Module, void) = .empty;
            defer seen.deinit(self.b.allocator);
            if (self.reusable(original, &seen)) return original;
        }
        if (self.copies.get(original)) |copy| return copy;
        const copy = self.b.allocator.create(std.Build.Module) catch @panic("OOM");
        copy.init(self.b, .{ .existing = original });
        copy.owner = self.b;
        copy.resolved_target = self.target;
        copy.optimize = self.optimize;
        copy.import_table = .empty;
        self.copies.put(self.b.allocator, original, copy) catch @panic("OOM");
        for (original.link_objects.items) |object| switch (object) {
            .other_step => std.debug.panic("zev target graphs require source dependencies, not precompiled objects", .{}),
            else => {},
        };
        var imports = original.import_table.iterator();
        while (imports.next()) |entry| copy.addImport(entry.key_ptr.*, self.clone(entry.value_ptr.*));
        return copy;
    }
};

fn equivalent(a: std.Target, b: std.Target) bool {
    return a.cpu.arch == b.cpu.arch and std.mem.eql(u8, a.cpu.model.name, b.cpu.model.name) and a.cpu.features.eql(b.cpu.features) and
        a.os.tag == b.os.tag and std.meta.eql(a.os.versionRange(), b.os.versionRange()) and a.abi == b.abi and a.ofmt == b.ofmt;
}
