const std = @import("std");
const m = @import("../dispatch/model.zig");
const abi = @import("abi.zig");
const text = @import("text.zig");
const profiles = @import("profiles.zig");
const graph = @import("graph.zig");
const build_identity = @import("identity.zig");
const audit = @import("audit.zig");
const backend = @import("backend.zig");

fn threadSupported(target: std.Target) bool {
    const architecture = target.cpu.arch == .x86_64 or target.cpu.arch == .aarch64 or target.cpu.arch == .riscv64;
    return architecture and (target.os.tag == .linux or target.os.tag == .macos or target.os.tag == .windows);
}

pub const Options = struct {
    name: []const u8,
    source: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    mode: m.Mode = .auto,
    scope: m.Scope = .process,
    namespace: ?[]const u8 = null,
    imports: []const std.Build.Module.Import = &.{},
    pic: ?bool = null,
    observe_calls: bool = false,
    object_backend: backend.Choice = .default,
};

const Case = struct { profile: m.Profile, entry: []const u8, requires_len: usize = 0, prefer_from: ?usize = null, target: std.Build.ResolvedTarget, need: m.Features };
const Entry = struct { name: []const u8, sig: abi.Signature, length_arg: ?usize, cases: std.ArrayList(Case) = .empty };
const Record = struct { b: *std.Build, key: []const u8, fingerprint: []const u8, module: *std.Build.Module, dep: *std.Build.Dependency, audit: audit.Description };
var records: std.ArrayList(Record) = .empty;
const ImplRecord = struct { b: *std.Build, key: []const u8, module: *std.Build.Module };
var implementations: std.ArrayList(ImplRecord) = .empty;
var dispatchers: std.ArrayList(ImplRecord) = .empty;

fn targetIdentity(out: *text.Text, target: std.Build.ResolvedTarget) void {
    out.print(":{s}:{s}:{s}:{any}:{s}:{s}:", .{ @tagName(target.result.cpu.arch), target.result.cpu.model.name, @tagName(target.result.os.tag), target.result.os.versionRange(), @tagName(target.result.abi), @tagName(target.result.ofmt) });
    featureSource(out, target.result.cpu.features);
    if (target.result.dynamic_linker.get()) |path| out.add(path);
}

fn makeImpl(b: *std.Build, dep: *std.Build.Dependency, options: Options, target: std.Build.ResolvedTarget, reuse: bool) *std.Build.Module {
    var identity: text.Text = .{ .b = b };
    identity.add(sourceId(b, options.source));
    if (options.source == .generated) identity.print(":source-node:{}:", .{@intFromPtr(options.source.generated.file)});
    targetIdentity(&identity, target);
    identity.print(":{s}:{any}:{}", .{ @tagName(options.optimize), options.pic, @intFromPtr(dep.module("zev")) });
    for (options.imports) |import| identity.print(":{s}:{}", .{ import.name, @intFromPtr(import.module) });
    const key = digest(b, identity.slice());
    for (implementations.items) |previous| if (previous.b == b and std.mem.eql(u8, previous.key, key)) return previous.module;
    var modules: graph.Graph = .{ .b = b, .target = target, .optimize = options.optimize, .reuse = reuse };
    const impl = b.createModule(.{ .root_source_file = options.source, .target = target, .optimize = options.optimize });
    impl.addImport("zev", modules.clone(dep.module("zev")));
    for (options.imports) |import| impl.addImport(import.name, modules.clone(import.module));
    implementations.append(b.allocator, .{ .b = b, .key = key, .module = impl }) catch @panic("OOM");
    return impl;
}

fn makeDispatch(b: *std.Build, dep: *std.Build.Dependency, options: Options) *std.Build.Module {
    const path = dep.path("src/dispatch/root.zig");
    var identity: text.Text = .{ .b = b };
    identity.add(sourceId(b, path));
    targetIdentity(&identity, options.target);
    identity.add(@tagName(options.optimize));
    const key = digest(b, identity.slice());
    for (dispatchers.items) |previous| if (previous.b == b and std.mem.eql(u8, previous.key, key)) return previous.module;
    const module = b.createModule(.{ .root_source_file = path, .target = options.target, .optimize = options.optimize });
    dispatchers.append(b.allocator, .{ .b = b, .key = key, .module = module }) catch @panic("OOM");
    return module;
}

fn digest(b: *std.Build, value: []const u8) []const u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(value, &hash, .{});
    return b.fmt("{x}", .{hash});
}

fn sourceId(b: *std.Build, source: std.Build.LazyPath) []const u8 {
    return switch (source) {
        .src_path => |p| b.fmt("{s}/{s}", .{ p.owner.build_root.path orelse ".", p.sub_path }),
        .cwd_relative => |p| p,
        .dependency => |p| b.fmt("{s}/{s}", .{ p.dependency.builder.build_root.path orelse ".", p.sub_path }),
        .generated => |p| b.fmt("generated:{s}:{s}", .{ p.file.step.name, p.sub_path }),
    };
}

fn candidate(b: *std.Build, options: Options, entry: *Entry, id: m.Profile, implementation: []const u8, required: usize, preferred: ?usize) void {
    if (id == .base) std.debug.panic("zev {s}: baseline is implicit, not a case", .{entry.name});
    if ((required != 0 or (preferred orelse 0) != 0) and entry.length_arg == null)
        std.debug.panic("zev {s}: length_arg is required for length constraints", .{entry.name});
    if (profiles.arch(id) != options.target.result.cpu.arch) return;
    if (id == .arm_sve and options.target.result.os.tag != .linux) return;
    if (id == .riscv_v and (options.target.result.os.tag != .linux or options.scope != .thread)) return;
    if (options.mode == .direct or !profiles.standardBaseline(options.target.query) or !profiles.runtimeSupported(options.target.result, options.scope)) return;
    const target = b.resolveTargetQuery(profiles.query(options.target.query, id));
    if (target.result.cpu.features.eql(options.target.result.cpu.features) and std.mem.eql(u8, implementation, entry.name)) return;
    entry.cases.append(b.allocator, .{ .profile = id, .entry = implementation, .requires_len = required, .prefer_from = preferred, .target = target, .need = profiles.requirements(options.target.result, target.result) }) catch @panic("OOM");
}

fn collect(b: *std.Build, options: Options, comptime api: anytype) []Entry {
    const fields = @typeInfo(@TypeOf(api)).@"struct".fields;
    if (fields.len == 0) @compileError("zev manifest must register at least one entry");
    const entries = b.allocator.alloc(Entry, fields.len) catch @panic("OOM");
    inline for (fields, 0..) |field, i| {
        const value = @field(api, field.name);
        const bare = @TypeOf(value) == type;
        const Signature = if (bare) value else value.signature;
        entries[i] = .{ .name = field.name, .sig = abi.parse(b, Signature), .length_arg = if (!bare and @hasField(@TypeOf(value), "length_arg")) value.length_arg else null };
        inline for (.{ "direct", "Plan", "Policy", "Host", "Manifest", "Kernel", "resolve", "resolveWith", "probe", "explain", "checkThread", "Profile", "manifest_id", "build_id", "object_ids", "backendFor" }) |reserved|
            if (std.mem.eql(u8, field.name, reserved)) std.debug.panic("zev reserved kernel name: {s}", .{field.name});
        if (entries[i].length_arg) |arg| {
            if (arg >= entries[i].sig.params.len or !entries[i].sig.params[arg].slice)
                std.debug.panic("zev {s}: length_arg must name a slice parameter", .{field.name});
        }
        if (bare) {
            if (options.target.result.cpu.arch == .x86_64) candidate(b, options, &entries[i], .x86_v3, field.name, 0, null);
        } else {
            var declared: std.EnumSet(m.Profile) = .empty;
            inline for (value.cases) |c| {
                const id: m.Profile = c.profile;
                if (declared.contains(id)) std.debug.panic("zev {s}: duplicate profile {s}", .{ field.name, @tagName(id) });
                declared.insert(id);
                candidate(b, options, &entries[i], id, if (@hasField(@TypeOf(c), "entry")) c.entry else field.name, if (@hasField(@TypeOf(c), "requires_len")) c.requires_len else 0, if (@hasField(@TypeOf(c), "prefer_from")) c.prefer_from else null);
            }
        }
    }
    return entries;
}

fn symbol(b: *std.Build, instance: []const u8, entry: Entry, id: m.Profile) []const u8 {
    var normalized: text.Text = .{ .b = b };
    entry.sig.zigType(&normalized);
    return b.fmt("zev_abi1_{s}_{s}_{s}", .{ instance[0..24], digest(b, normalized.slice())[0..16], digest(b, b.fmt("{s}:{s}", .{ entry.name, @tagName(id) }))[0..16] });
}

fn header(out: *text.Text) void {
    out.add("const std = @import(\"std\"); const impl = @import(\"impl\");\n");
}

fn objectHeader(out: *text.Text, panic_symbol: []const u8, profile: []const u8) void {
    header(out);
    // FullPanic's generated helper names include the callback name. Keep them
    // distinct across groups and ISA objects so their callgraphs stay attributable.
    const forward = out.b.fmt("forward_{s}_{s}", .{ panic_symbol, profile });
    out.print("pub const panic = std.debug.FullPanic({s});\nfn {s}(message: []const u8, return_address: ?usize) noreturn {{ _ = return_address; ", .{ forward, forward });
    out.print("@extern(*const fn ([*]const u8, usize) callconv(.c) void, .{{ .name = {s} }})(message.ptr, message.len); @trap(); }}\n", .{text.quoted(out.b, panic_symbol)});
}

fn directSource(out: *text.Text, entries: []const Entry, observe: bool) void {
    for (entries) |entry| abi.validate(out, entry.name, entry.name, "base", entry.sig);
    out.add("pub const direct = struct {\n");
    for (entries, 0..) |entry, i| {
        out.print("pub inline fn {s}(", .{text.identifier(out.b, entry.name)});
        entry.sig.parameters(out, false, true);
        out.print(") {s} {{ ", .{entry.sig.result});
        if (observe) out.print("record({d}, @intFromEnum(Profile.base)); ", .{i});
        out.print("return impl.{s}(", .{text.identifier(out.b, entry.name)});
        entry.sig.arguments(out, .normal);
        out.add("); }\n");
    }
    out.add("};\n");
}

fn wrapper(out: *text.Text, entry: Entry, index: usize, implementation: []const u8, id: m.Profile, required: usize, function_name: []const u8, observer: ?[]const u8) void {
    abi.validate(out, entry.name, implementation, @tagName(id), entry.sig);
    out.print("fn {s}_{d}(", .{ function_name, index });
    entry.sig.parameters(out, true, true);
    out.print(") callconv(.c) {s} {{ ", .{entry.sig.result});
    if (required != 0) out.print("if (n{d} < {d}) @panic(\"zev entry called below requires_len\"); ", .{ entry.length_arg.?, required });
    if (observer) |name| out.print("@extern(*const fn (usize, usize) callconv(.c) void, .{{ .name = {s} }})({d}, {d}); ", .{ text.quoted(out.b, name), index, @intFromEnum(id) });
    out.print("return impl.{s}(", .{text.identifier(out.b, implementation)});
    entry.sig.arguments(out, .unpack);
    out.add("); }\n");
}

fn policySource(out: *text.Text, entries: []const Entry) void {
    out.add("pub const Profile = d.model.Profile; pub const Policy = struct { pick: d.model.Pick = .planned, deny: std.EnumSet(Profile) = .empty, require: struct {\n");
    for (entries) |entry| out.print("{s}: ?Profile = null,\n", .{text.identifier(out.b, entry.name)});
    out.add("} = .{} };\n");
}

fn featureSource(out: *text.Text, features: m.Features) void {
    out.add("d.features(&.{");
    for (0..m.Features.needed_bit_count) |i| if (features.isEnabled(@intCast(i))) out.print("{d},", .{i});
    out.add("})");
}

fn caseSource(out: *text.Text, c: Case, scope: m.Scope) void {
    out.print(".{{ .profile = .{s}, .arch = .{s}, .os = .{s}, .abi = .{s}, .need = ", .{ @tagName(c.profile), @tagName(c.target.result.cpu.arch), @tagName(c.target.result.os.tag), @tagName(c.target.result.abi) });
    featureSource(out, c.need);
    const x = c.target.result.cpu.arch == .x86_64;
    out.print(", .need_xsave = {}, .need_avx = {}, .need_avx512 = {}, .requires_len = {d}, .prefer_from = ", .{ x and std.Target.x86.featureSetHas(c.need, .xsave), x and std.Target.x86.featureSetHas(c.need, .avx), x and std.Target.x86.featureSetHas(c.need, .avx512f), c.requires_len });
    if (c.prefer_from) |len| out.print("{d}", .{len}) else out.add("null");
    out.print(", .need_sve = {}, .need_rvv = {}, .scope = .{s} }},\n", .{ c.target.result.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(c.need, .sve), c.target.result.cpu.arch == .riscv64 and std.Target.riscv.featureSetHas(c.need, .v), @tagName(scope) });
}

fn planSource(out: *text.Text, entries: []const Entry, mode: m.Mode, scope: m.Scope, target: []const u8, instance: []const u8, observer: ?[]const u8) void {
    const runtime = mode == .runtime;
    if (runtime) for (entries, 0..) |entry, i| {
        out.print("const Entry_{d} = ", .{i});
        entry.sig.entryType(out);
        out.add(";\n");
        wrapper(out, entry, i, entry.name, .base, 0, "base", observer);
        out.print("const candidates_{d}: [{d}]d.model.Candidate = .{{\n", .{ i, entry.cases.items.len });
        for (entry.cases.items) |c| caseSource(out, c, scope);
        out.add("};\n");
        out.print("const functions_{d}: [{d}]Entry_{d} = .{{", .{ i, entry.cases.items.len, i });
        for (entry.cases.items) |c| out.print("@extern(Entry_{d}, .{{ .name = {s} }}),", .{ i, text.quoted(out.b, symbol(out.b, instance, entry, c.profile)) });
        out.add("};\n");
    };
    out.add("pub const Plan = struct {\n");
    if (scope == .thread) out.add("owner: d.probe.thread.Key,\n");
    if (runtime) {
        out.add("host: d.model.Evidence, policy: Policy,\n");
        for (entries, 0..) |entry, i| out.print("route_{d}: d.selector.Routes(Entry_{d}, {d}), meta_{d}: d.selector.Selection({d}),\n", .{ i, i, entry.cases.items.len, i, entry.cases.items.len });
    }
    if (scope == .thread) out.add("pub inline fn checkThread(self: *const Plan) error{WrongThread}!void { return self.owner.check(); }\n");
    for (entries, 0..) |entry, i| {
        out.print("pub inline fn {s}(self: *const Plan", .{text.identifier(out.b, entry.name)});
        if (entry.sig.params.len != 0) out.add(", ");
        entry.sig.parameters(out, false, true);
        out.print(") {s} {{ ", .{entry.sig.result});
        if (scope == .thread) out.add("self.owner.assertCurrent(); ");
        if (runtime) {
            out.print("return self.route_{d}.", .{i});
            if (entry.length_arg) |arg| out.print("function(a{d}.len)", .{arg}) else out.add("entries[0]");
            out.add("(");
            entry.sig.arguments(out, .pack);
            out.add("); }\n");
        } else {
            if (scope == .process) out.add("_ = self; ");
            out.print("return direct.{s}(", .{text.identifier(out.b, entry.name)});
            entry.sig.arguments(out, .normal);
            out.add("); }\n");
        }
    }
    out.add("pub fn explain(self: *const Plan, comptime kernel: Kernel, len: usize) switch (kernel) {");
    for (entries) |entry| out.print(".{s} => d.diagnostic.Explanation({d}),", .{ text.identifier(out.b, entry.name), if (runtime) entry.cases.items.len else @as(usize, 0) });
    out.add("} { ");
    if (scope == .thread) out.add("self.owner.assertCurrent(); ");
    out.add("switch (kernel) {\n");
    for (entries, 0..) |entry, i| {
        _ = i;
        out.print(".{s} => {{\n", .{text.identifier(out.b, entry.name)});
        if (runtime) {
            const index = for (entries, 0..) |e, j| {
                if (std.mem.eql(u8, e.name, entry.name)) break j;
            } else unreachable;
            out.print("var reasons = self.meta_{d}.reasons; var selected: Profile = .base; const chosen = self.meta_{d}.at(", .{ index, index });
            if (entry.length_arg != null) out.add("len") else out.add("0");
            out.add(");\n");
            out.print("for (candidates_{d}, 0..) |c, j| {{ if (chosen == j) selected = c.profile; if (reasons[j] == .eligible) {{ if (len < c.requires_len) {{ reasons[j] = .below_required_length; }} else if (self.policy.require.{s} == null and self.policy.pick == .planned and len < (c.prefer_from orelse 0)) {{ reasons[j] = .below_preferred_length; }} else if (chosen != j) {{ reasons[j] = .lower_priority; }} }} }}\n", .{ index, text.identifier(out.b, entry.name) });
            out.print("return .{{ .kernel = {s}, .mode = .runtime, .target = {s}, .manifest_id = manifest_id, .length = len, .compiled = .{{ .base,", .{ text.quoted(out.b, entry.name), text.quoted(out.b, target) });
            for (entry.cases.items) |c| out.print(".{s},", .{@tagName(c.profile)});
            out.add("}, .reasons = reasons, .selected = selected, .probe_source = @tagName(self.host.source), .probe_failure = self.host.failure, .sve_vector_bytes = self.host.sve_vector_bytes, .rvv_control = self.host.rvv_control, .build_id = build_id, .backend = backendFor(selected)");
            if (scope == .thread) out.add(", .scope = .thread, .thread_owner = self.owner.id");
            out.add(" };\n");
        } else {
            if (scope == .process) out.add("_ = self; ");
            out.print("return .{{ .kernel = {s}, .mode = .direct, .target = {s}, .manifest_id = manifest_id, .length = len, .compiled = .{{.base}}, .reasons = .{{}}, .selected = .base, .probe_source = \"baseline\", .build_id = build_id, .backend = backendFor(.base)", .{ text.quoted(out.b, entry.name), text.quoted(out.b, target) });
            if (scope == .thread) out.add(", .scope = .thread, .thread_owner = self.owner.id");
            out.add(" };\n");
        }
        out.add("},\n");
    }
    out.add("} } };\n");
    out.add("pub const Kernel = enum { ");
    for (entries) |entry| out.print("{s},", .{text.identifier(out.b, entry.name)});
    out.add("};\n");
}

fn observationSource(out: *text.Text, entries: []const Entry, observer: []const u8) void {
    out.print("var counts: [{d}][{d}]std.atomic.Value(usize) = @splat(@splat(std.atomic.Value(usize).init(0)));\n", .{ entries.len, @typeInfo(m.Profile).@"enum".fields.len });
    out.add("fn record(entry: usize, profile: usize) callconv(.c) void { _ = counts[entry][profile].fetchAdd(1, .monotonic); }\n");
    out.print("comptime {{ @export(&record, .{{ .name = {s} }}); }}\n", .{text.quoted(out.b, observer)});
    out.add("pub fn observed(comptime kernel: Kernel, profile: Profile) usize { const entry = switch (kernel) {");
    for (entries, 0..) |entry, i| out.print(".{s} => {d},", .{ text.identifier(out.b, entry.name), i });
    out.add("}; return counts[entry][@intFromEnum(profile)].load(.monotonic); }\n");
}

fn resolveSource(out: *text.Text, entries: []const Entry, runtime: bool, scope: m.Scope) void {
    out.print("pub const Host = d.probe.{s};\npub const probe = d.probe.{s};\n", .{ if (scope == .thread) "ThreadHost" else "Host", if (scope == .thread) "probeThread" else "probe" });
    if (runtime) {
        out.add("pub fn resolve(io: std.Io, policy: Policy) !Plan { return resolveWith(probe(io), policy); }\n");
        out.print("pub fn resolveWith(host: Host, policy: Policy) !Plan {{ const evidence = try d.probe.{s}(host); var plan: Plan = undefined; plan.host = evidence; plan.policy = policy;\n", .{if (scope == .thread) "inspectThread" else "inspect"});
        if (scope == .thread) out.add("plan.owner = host._owner;\n");
        for (entries, 0..) |entry, i| out.print("const selection_{d} = try d.selector.select({d}, candidates_{d}, evidence, .{{ .pick = policy.pick, .deny = policy.deny, .require = policy.require.{s} }}); plan.route_{d} = .bind(selection_{d}, &base_{d}, functions_{d}); plan.meta_{d} = selection_{d};\n", .{ i, entry.cases.items.len, i, text.identifier(out.b, entry.name), i, i, i, i, i, i });
        out.add("return plan; }\n");
    } else {
        out.add("pub fn resolve(io: std.Io, policy: Policy) error{UnavailableProfile}!Plan { _ = io;\n");
        for (entries) |entry| out.print("if (policy.require.{s} != null) return error.UnavailableProfile;\n", .{text.identifier(out.b, entry.name)});
        out.add(if (scope == .thread) "return .{ .owner = d.probe.thread.capture() }; }\n" else "return .{}; }\n");
        if (scope == .thread) {
            out.add("pub fn resolveWith(host: Host, policy: Policy) error{InvalidHost,WrongThread,UnavailableProfile}!Plan { _ = try d.probe.inspectThread(host);\n");
            for (entries) |entry| out.print("if (policy.require.{s} != null) return error.UnavailableProfile;\n", .{text.identifier(out.b, entry.name)});
            out.add("return .{ .owner = host._owner }; }\n");
        } else out.add("pub fn resolveWith(host: Host, policy: Policy) error{UnavailableProfile}!Plan { _ = host; return resolve(undefined, policy); }\n");
    }
}

pub fn addKernels(b: *std.Build, dep: *std.Build.Dependency, options: Options, comptime api: anytype) *std.Build.Module {
    if (options.name.len == 0) std.debug.panic("zev kernel group needs a name", .{});
    if (options.scope == .unknown) std.debug.panic("zev kernel scope must be process or thread", .{});
    if (options.scope == .thread and !threadSupported(options.target.result)) std.debug.panic("zev thread scope requires a supported 64-bit Linux, macOS or Windows target", .{});
    const entries = collect(b, options, api);
    var has_candidates = false;
    for (entries) |entry| has_candidates = has_candidates or entry.cases.items.len != 0;
    const can_runtime = profiles.standardBaseline(options.target.query) and profiles.runtimeSupported(options.target.result, options.scope) and has_candidates;
    const reason: m.ModeReason = if (options.mode == .direct) .explicit_direct else if (can_runtime) .runtime_selected else if (options.target.query.cpu_model == .native or (options.target.query.cpu_model == .determined_by_arch_os and options.target.query.cpu_arch == null)) .native_target else if (!profiles.standardBaseline(options.target.query)) .nonbaseline_target else if (!profiles.runtimeSupported(options.target.result, options.scope)) .unsupported_platform else .no_candidates;
    const mode: m.Mode = switch (options.mode) {
        .direct => .direct,
        .auto => if (can_runtime) .runtime else .direct,
        .runtime => if (can_runtime) .runtime else std.debug.panic("zev runtime unavailable: {s}; requires a standard baseline, supported probe platform and additional candidates", .{@tagName(reason)}),
    };
    const key = b.fmt("{s}:{s}", .{ options.namespace orelse b.build_root.path orelse ".", options.name });
    var identity: text.Text = .{ .b = b };
    identity.print("abi1:{s}:{s}", .{ key, sourceId(b, options.source) });
    const instance = digest(b, identity.slice());
    const observer = if (options.observe_calls) b.fmt("zev_observe_abi1_{s}", .{instance[0..24]}) else null;
    const panic_symbol = b.fmt("zev_panic_abi1_{s}", .{instance[0..24]});
    const triple = options.target.result.zigTriple(b.allocator) catch @panic("OOM");
    var source: text.Text = .{ .b = b };
    header(&source);
    source.add("const d = @import(\"dispatch\");\n");
    source.print("pub const Manifest = struct {{ pub const mode = d.model.Mode.{s}; pub const reason = d.model.ModeReason.{s}; pub const scope = d.model.Scope.{s}; pub const group = {s}; pub const target = {s}; pub const observe_calls = {}; pub const object_backend = {s}; }};\n", .{ @tagName(mode), @tagName(reason), @tagName(options.scope), text.quoted(b, options.name), text.quoted(b, triple), options.observe_calls, text.quoted(b, @tagName(options.object_backend)) });
    directSource(&source, entries, options.observe_calls);
    policySource(&source, entries);
    backend.emitPlan(&source, instance, entries, mode == .runtime);
    planSource(&source, entries, mode, options.scope, triple, instance, observer);
    resolveSource(&source, entries, mode == .runtime, options.scope);
    if (mode == .runtime) {
        source.add("fn forwardPanic(p: [*]const u8, n: usize) callconv(.c) noreturn { std.debug.panic(\"{s}\", .{p[0..n]}); }\n");
        source.print("comptime {{ @export(&forwardPanic, .{{ .name = {s} }}); }}\n", .{text.quoted(b, panic_symbol)});
    }
    if (observer) |name| observationSource(&source, entries, name);
    identity.print(":{s}:{s}:{s}:{any}:", .{ @tagName(options.optimize), @tagName(options.mode), @import("builtin").zig_version_string, options.pic });
    targetIdentity(&identity, options.target);
    identity.add(source.slice());
    for (options.imports) |import| {
        identity.add(import.name);
        if (import.module.root_source_file) |path| identity.add(sourceId(b, path));
    }
    const manifest_id = digest(b, identity.slice());
    if (options.source == .generated) identity.print(":source-node:{}:", .{@intFromPtr(options.source.generated.file)});
    for (options.imports) |import| identity.print(":{s}:{}", .{ import.name, @intFromPtr(import.module) });
    const fingerprint = digest(b, identity.slice());
    for (records.items) |record| if (record.b == b and std.mem.eql(u8, record.key, key)) {
        if (!std.mem.eql(u8, record.fingerprint, fingerprint)) std.debug.panic("zev group {s} already registered with a different configuration; use a distinct namespace", .{options.name});
        return record.module;
    };
    source.print("pub const manifest_id = {s};\n", .{text.quoted(b, manifest_id)});
    source.add("const stamp = @import(\"build_stamp\"); pub const object_ids = stamp.object_ids;\n");
    source.print("pub const build_id = @extern(*const [64]u8, .{{ .name = {s} }})[0..];\n", .{text.quoted(b, b.fmt("zev_build_id_{s}", .{instance[0..24]}))});
    // Each embedding compilation owns a strong definition. A shared data-only
    // archive member can otherwise satisfy two identical static namespaces once
    // without causing the required duplicate-instance link failure.
    source.add("fn instanceIdentity() callconv(.c) *const [64]u8 { return @ptrCast(build_id.ptr); }\n");
    source.print("comptime {{ @export(&instanceIdentity, .{{ .name = {s}, .linkage = .strong }}); }}\n", .{text.quoted(b, b.fmt("zev_instance_abi1_{s}", .{instance[0..24]}))});
    const generated = b.addWriteFiles();
    const plan_path = generated.add(b.fmt("{s}/plan.zig", .{instance[0..24]}), source.slice());
    const impl = makeImpl(b, dep, options, options.target, true);
    const dispatch = makeDispatch(b, dep, options);
    const plan = b.createModule(.{ .root_source_file = plan_path, .target = options.target, .optimize = options.optimize, .pic = options.pic });
    plan.addImport("impl", impl);
    plan.addImport("dispatch", dispatch);
    var proof_source: text.Text = .{ .b = b };
    objectHeader(&proof_source, panic_symbol, "base_identity");
    for (entries, 0..) |entry, i| {
        wrapper(&proof_source, entry, i, entry.name, .base, 0, "entry", observer);
        proof_source.print("comptime {{ @export(&entry_{d}, .{{ .name = {s} }}); }}\n", .{ i, text.quoted(b, b.fmt("zev_identity_base_{s}_{d}", .{ instance[0..24], i })) });
    }
    const proof_files = b.addWriteFiles();
    const proof_root = b.createModule(.{ .root_source_file = proof_files.add("base_identity.zig", proof_source.slice()), .target = options.target, .optimize = options.optimize, .pic = options.pic });
    proof_root.addImport("impl", impl);
    const baseline = b.addObject(.{ .name = b.fmt("zev-{s}-identity-base", .{instance[0..24]}), .root_module = proof_root });
    baseline.lto = .none;
    var objects: std.ArrayList(*std.Build.Step.Compile) = .empty;
    var object_profiles: std.ArrayList([]const u8) = .empty;
    var audit_components: std.ArrayList(audit.Component) = .empty;
    if (mode == .runtime) {
        var built: std.EnumSet(m.Profile) = .empty;
        for (entries) |entry| for (entry.cases.items) |c| {
            if (built.contains(c.profile)) continue;
            built.insert(c.profile);
            var object_source: text.Text = .{ .b = b };
            objectHeader(&object_source, panic_symbol, @tagName(c.profile));
            backend.emitObject(&object_source, instance, c.profile);
            for (entries, 0..) |registered, i| for (registered.cases.items) |variant| if (variant.profile == c.profile) {
                wrapper(&object_source, registered, i, variant.entry, c.profile, variant.requires_len, "entry", observer);
                object_source.print("comptime {{ @export(&entry_{d}, .{{ .name = {s} }}); }}\n", .{ i, text.quoted(b, symbol(b, instance, registered, c.profile)) });
            };
            // Keep the object source path independent of plan/performance changes.
            const object_files = b.addWriteFiles();
            const path = object_files.add(b.fmt("{s}/{s}.zig", .{ instance[0..24], @tagName(c.profile) }), object_source.slice());
            const leaf = makeImpl(b, dep, options, c.target, false);
            const root = b.createModule(.{ .root_source_file = path, .target = c.target, .optimize = options.optimize, .pic = options.pic });
            root.addImport("impl", leaf);
            const object = b.addObject(.{ .name = b.fmt("zev-{s}-{s}", .{ instance[0..24], @tagName(c.profile) }), .root_module = root });
            backend.apply(object, options.object_backend);
            object.lto = .none;
            plan.addObject(object);
            objects.append(b.allocator, object) catch @panic("OOM");
            object_profiles.append(b.allocator, @tagName(c.profile)) catch @panic("OOM");
            var symbols: std.ArrayList([]const u8) = .empty;
            for (entries) |registered| for (registered.cases.items) |variant| if (variant.profile == c.profile) {
                symbols.append(b.allocator, symbol(b, instance, registered, c.profile)) catch @panic("OOM");
            };
            audit_components.append(b.allocator, .{ .profile = @tagName(c.profile), .object = object, .target = c.target.result, .symbols = symbols.items }) catch @panic("OOM");
        };
    }
    build_identity.add(b, dep, plan, options.source, impl, source.slice(), baseline, objects.items, object_profiles.items, b.fmt("zev_build_id_{s}", .{instance[0..24]}));
    records.append(b.allocator, .{ .b = b, .key = key, .fingerprint = fingerprint, .module = plan, .dep = dep, .audit = .{
        .target = options.target.result,
        .runtime = mode == .runtime,
        .instance = instance,
        .baseline = baseline,
        .components = audit_components.items,
    } }) catch @panic("OOM");
    return plan;
}

pub fn auditKernels(b: *std.Build, artifact: *std.Build.Step.Compile, module: *std.Build.Module) *std.Build.Step.Run {
    for (records.items) |record| if (record.b == b and record.module == module) return audit.add(b, record.dep, artifact, module, record.audit);
    std.debug.panic("zev audit requires a module returned by addKernels", .{});
}

pub fn auditKernelGroups(b: *std.Build, artifact: *std.Build.Step.Compile, modules: []const *std.Build.Module) *std.Build.Step.Run {
    return auditKernelGroupsWithOptions(b, artifact, modules, .{});
}

pub const AuditOptions = audit.Options;

pub fn auditKernelGroupsWithOptions(b: *std.Build, artifact: *std.Build.Step.Compile, modules: []const *std.Build.Module, options: AuditOptions) *std.Build.Step.Run {
    var groups: std.ArrayList(audit.Group) = .empty;
    for (modules) |module| {
        const record = for (records.items) |entry| {
            if (entry.b == b and entry.module == module) break entry;
        } else std.debug.panic("zev audit requires addKernels modules", .{});
        groups.append(b.allocator, .{ .dep = record.dep, .module = module, .description = record.audit }) catch @panic("OOM");
    }
    return audit.addGroupsWithOptions(b, artifact, groups.items, options);
}

/// Internal build-test hook: signature errors now occur in the identity object.
pub fn validationArtifact(b: *std.Build, module: *std.Build.Module) *std.Build.Step.Compile {
    for (records.items) |record| if (record.b == b and record.module == module) return record.audit.baseline;
    std.debug.panic("zev validation requires an addKernels module", .{});
}
