const std = @import("std");

pub const Component = struct { profile: []const u8, object: *std.Build.Step.Compile, target: std.Target, symbols: []const []const u8 };
pub const Description = struct { target: std.Target, runtime: bool, instance: []const u8, baseline: *std.Build.Step.Compile, components: []const Component };
pub const Group = struct { dep: *std.Build.Dependency, module: *std.Build.Module, description: Description };
/// Audit a post-link artifact using this compile step as its symbol companion.
/// The auditor requires identical runtime sections before using companion symbols.
pub const Options = struct { artifact: ?std.Build.LazyPath = null };
const Config = struct { b: *std.Build, python: []const u8, objdump: ?[]const u8 };
var configs: std.ArrayList(Config) = .empty;

fn python(b: *std.Build) []const u8 {
    for (configs.items) |config| if (config.b == b) return config.python;
    const command = b.option([]const u8, "audit-python", "Python with tools/requirements-audit.txt installed") orelse "python3";
    configs.append(b.allocator, .{ .b = b, .python = command, .objdump = b.option([]const u8, "audit-objdump", "LLVM objdump used for final ISA audit") }) catch @panic("OOM");
    return command;
}

fn featureNames(b: *std.Build, target: std.Target, llvm: bool) []const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    for (target.cpu.arch.allFeaturesList(), 0..) |feature, i| if (target.cpu.features.isEnabled(@intCast(i))) {
        if (llvm) {
            if (feature.llvm_name) |name| names.append(b.allocator, name) catch @panic("OOM");
        } else names.append(b.allocator, feature.name) catch @panic("OOM");
    };
    return names.items;
}

pub fn add(b: *std.Build, dep: *std.Build.Dependency, artifact: *std.Build.Step.Compile, module: *std.Build.Module, description: Description) *std.Build.Step.Run {
    return addGroups(b, artifact, &.{.{ .dep = dep, .module = module, .description = description }});
}

pub fn addGroups(b: *std.Build, artifact: *std.Build.Step.Compile, groups: []const Group) *std.Build.Step.Run {
    return addGroupsWithOptions(b, artifact, groups, .{});
}

pub fn addGroupsWithOptions(b: *std.Build, artifact: *std.Build.Step.Compile, groups: []const Group, options: Options) *std.Build.Step.Run {
    if (groups.len == 0) std.debug.panic("zev audit needs at least one kernel group", .{});
    const dep = groups[0].dep;
    const target = artifact.root_module.resolved_target orelse b.graph.host;
    const description = groups[0].description;
    if (target.result.cpu.arch != description.target.cpu.arch or target.result.os.tag != description.target.os.tag or
        target.result.abi != description.target.abi or !target.result.cpu.features.eql(description.target.cpu.features))
        std.debug.panic("zev audit requires the consumer and kernel deployment target to match", .{});
    const Info = struct { profile: []const u8, features: []const []const u8, llvm_features: []const []const u8, symbols: []const []const u8 };
    const GroupInfo = struct { identity_symbol: []const u8, components: []const Info };
    const group_info = b.allocator.alloc(GroupInfo, groups.len) catch @panic("OOM");
    for (groups, group_info) |group, *info| {
        if (target.result.cpu.arch != group.description.target.cpu.arch or target.result.os.tag != group.description.target.os.tag or
            target.result.abi != group.description.target.abi or !target.result.cpu.features.eql(group.description.target.cpu.features))
            std.debug.panic("zev group and final artifact deployment target differ", .{});
        const components = b.allocator.alloc(Info, group.description.components.len) catch @panic("OOM");
        for (group.description.components, components) |component, *entry| entry.* = .{
            .profile = component.profile,
            .features = featureNames(b, component.target, false),
            .llvm_features = featureNames(b, component.target, true),
            .symbols = component.symbols,
        };
        info.* = .{ .identity_symbol = b.fmt("zev_build_id_{s}", .{group.description.instance[0..24]}), .components = components };
        // Audited group identities must survive section GC even when the
        // application never requests explain/build_id. This is a strong link
        // reference, preserving the exact exported data used by the report.
        artifact.forceUndefinedSymbol(if (target.result.ofmt == .macho) b.fmt("_{s}", .{info.identity_symbol}) else info.identity_symbol);
    }
    const metadata = std.json.Stringify.valueAlloc(b.allocator, .{
        .schema = "zev.audit/2",
        .zig = b.graph.zig_exe,
        .arch = @tagName(target.result.cpu.arch),
        .os = @tagName(target.result.os.tag),
        .baseline_features = featureNames(b, target.result, false),
        .baseline_llvm_features = featureNames(b, target.result, true),
        .groups = group_info,
        .optimize = @tagName(artifact.root_module.optimize orelse .Debug),
        .pic = artifact.root_module.pic,
        .strip = options.artifact != null or artifact.root_module.strip == true,
        .lto = @tagName(artifact.lto orelse .none),
        .link_gc_sections = artifact.link_gc_sections,
    }, .{}) catch @panic("OOM");
    const files = b.addWriteFiles();
    const run = b.addSystemCommand(&.{python(b)});
    run.addFileArg(dep.path("tools/audit_instructions.py"));
    for ([_][]const u8{ "disassembly.py", "elf_tables.py", "sections.py", "x86.py", "arm.py", "riscv.py", "riscv_flow.py", "__init__.py" }) |name| run.addFileInput(dep.path(b.fmt("tools/isa_audit/{s}", .{name})));
    for (configs.items) |config| if (config.b == b) {
        if (config.objdump) |objdump| run.addArgs(&.{ "--objdump", objdump });
    };
    run.addArgs(&.{"--manifest"});
    run.addFileArg(files.add("audit_manifest.json", metadata));
    run.addArg("--artifact");
    run.addFileArg(options.artifact orelse artifact.getEmittedBin());
    if (options.artifact != null) {
        run.addArg("--symbols");
        run.addFileArg(artifact.getEmittedBin());
    }
    for (groups, 0..) |group, i| {
        run.addArgs(&.{ "--group", b.fmt("{d}", .{i}) });
        run.addFileArg(group.module.import_table.get("build_stamp").?.root_source_file.?);
        run.addFileArg(group.description.baseline.getEmittedBin());
        for (group.description.components) |component| {
            run.addArgs(&.{ "--object", b.fmt("{d}", .{i}), component.profile });
            run.addFileArg(component.object.getEmittedBin());
        }
    }
    run.addArg("--output");
    _ = run.addOutputFileArg("instruction_audit.json");
    return run;
}
