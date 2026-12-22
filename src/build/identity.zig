const std = @import("std");

const Input = struct { path: []const u8 };
const Tool = struct { b: *std.Build, exe: *std.Build.Step.Compile };
var tools: std.ArrayList(Tool) = .empty;

fn hashTool(b: *std.Build, dep: *std.Build.Dependency) *std.Build.Step.Compile {
    for (tools.items) |tool| if (tool.b == b) return tool.exe;
    const exe = b.addExecutable(.{ .name = "zev-build-identity", .root_module = b.createModule(.{
        .root_source_file = dep.path("src/build/hash_inputs.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
    }) });
    tools.append(b.allocator, .{ .b = b, .exe = exe }) catch @panic("OOM");
    return exe;
}

const Sources = struct {
    b: *std.Build,
    inputs: std.ArrayList(Input) = .empty,
    roots: std.StringHashMapUnmanaged(void) = .empty,
    modules: std.AutoHashMapUnmanaged(*std.Build.Module, void) = .empty,

    fn addModule(self: *@This(), module: *std.Build.Module) void {
        if (self.modules.contains(module)) return;
        self.modules.put(self.b.allocator, module, {}) catch @panic("OOM");
        if (module.root_source_file) |path| {
            if (path != .generated) self.addRoot(std.fs.path.dirname(path.getPath(self.b)) orelse ".");
        }
        var imports = module.import_table.iterator();
        while (imports.next()) |entry| self.addModule(entry.value_ptr.*);
    }

    fn addRoot(self: *@This(), root: []const u8) void {
        if (self.roots.contains(root)) return;
        self.roots.put(self.b.allocator, root, {}) catch @panic("OOM");
        const io = self.b.graph.io;
        const dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| std.debug.panic("zev cannot read identity sources {s}: {s}", .{ root, @errorName(err) });
        defer dir.close(io);
        var walker = dir.walkSelectively(self.b.allocator) catch @panic("OOM");
        defer walker.deinit();
        while (walker.next(io) catch |err| std.debug.panic("zev cannot enumerate identity sources: {s}", .{@errorName(err)})) |entry| {
            if (entry.basename[0] == '.') continue;
            if (entry.kind == .directory) {
                if (std.mem.eql(u8, entry.basename, "zig-out") or std.mem.eql(u8, entry.basename, "node_modules") or std.mem.eql(u8, entry.basename, "target")) continue;
                walker.enter(io, entry) catch |err| std.debug.panic("zev cannot enter source directory: {s}", .{@errorName(err)});
            } else if (entry.kind == .file) {
                const extension = std.fs.path.extension(entry.path);
                const wanted = for ([_][]const u8{ ".zig", ".zon", ".h", ".c", ".cpp", ".s", ".S", ".inc", ".def" }) |ext| {
                    if (std.mem.eql(u8, extension, ext)) break true;
                } else false;
                if (wanted) self.inputs.append(self.b.allocator, .{ .path = std.fs.path.join(self.b.allocator, &.{ root, entry.path }) catch @panic("OOM") }) catch @panic("OOM");
            }
        }
    }
};

pub fn add(b: *std.Build, dep: *std.Build.Dependency, plan: *std.Build.Module, primary: std.Build.LazyPath, impl: *std.Build.Module, seed: []const u8, baseline: *std.Build.Step.Compile, objects: []const *std.Build.Step.Compile, profiles: []const []const u8, identity_symbol: []const u8) void {
    var sources: Sources = .{ .b = b };
    sources.addModule(impl);
    std.mem.sort(Input, sources.inputs.items, {}, struct {
        fn less(_: void, a: Input, z: Input) bool {
            return std.mem.lessThan(u8, a.path, z.path);
        }
    }.less);
    const files = b.addWriteFiles();
    const seed_path = files.add("configuration.txt", seed);
    const map_path = files.add("source-map.json", std.json.Stringify.valueAlloc(b.allocator, sources.inputs.items, .{}) catch @panic("OOM"));
    const run = b.addRunArtifact(hashTool(b, dep));
    run.addArg("--seed");
    run.addFileArg(seed_path);
    run.addArg("--source-map");
    run.addFileArg(map_path);
    for (sources.inputs.items) |input| run.addFileInput(.{ .cwd_relative = input.path });
    run.addArg("--source");
    run.addFileArg(primary);
    run.addArgs(&.{ "--object", "base" });
    run.addFileArg(baseline.getEmittedBin());
    for (objects, profiles) |object, profile| {
        run.addArgs(&.{ "--object", profile });
        run.addFileArg(object.getEmittedBin());
    }
    const stamp = b.createModule(.{ .root_source_file = run.captureStdOut(.{ .basename = "build_stamp.zig" }), .target = plan.resolved_target, .optimize = plan.optimize });
    plan.addImport("build_stamp", stamp);
    // A separate data object keeps the exported identity independent of lazy
    // analysis and constant folding in the consuming compiler backend. The
    // identity hashes the code objects; this derived data cannot hash itself.
    const identity_source = files.add("export_identity.zig", b.fmt(
        "const stamp = @import(\"stamp\"); comptime {{ @export(&stamp.identity_bytes, .{{ .name = \"{s}\" }}); }}\n",
        .{identity_symbol},
    ));
    const identity_module = b.createModule(.{ .root_source_file = identity_source, .target = plan.resolved_target, .optimize = plan.optimize });
    identity_module.addImport("stamp", stamp);
    // The ELF file symbol must not have the same name as the exported data.
    const identity_object = b.addObject(.{ .name = b.fmt("zev_identity_data_{s}", .{identity_symbol}), .root_module = identity_module });
    identity_object.lto = .none;
    plan.addObject(identity_object);
}
