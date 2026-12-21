const std = @import("std");
const text = @import("text.zig");

pub const Param = struct { name: []const u8, slice: bool = false, constant: bool = false, child: []const u8 = "", declared_noalias: bool = false };
pub const Signature = struct {
    params: []const Param,
    result: []const u8,
    pub fn parameters(self: Signature, out: *text.Text, raw: bool, names: bool) void {
        for (self.params, 0..) |p, i| {
            if (i != 0) out.add(", ");
            if (!raw and p.declared_noalias) out.add("noalias ");
            if (names) out.print("a{d}: ", .{i});
            if (raw and p.slice) {
                out.print("[*]{s}{s}, ", .{ if (p.constant) "const " else "", p.child });
                if (names) out.print("n{d}: ", .{i});
                out.add("usize");
            } else out.add(p.name);
        }
    }
    pub fn arguments(self: Signature, out: *text.Text, direction: enum { normal, unpack, pack }) void {
        for (self.params, 0..) |p, i| {
            if (i != 0) out.add(", ");
            switch (direction) {
                .normal => out.print("a{d}", .{i}),
                .unpack => if (p.slice) out.print("a{d}[0..n{d}]", .{ i, i }) else out.print("a{d}", .{i}),
                .pack => if (p.slice) out.print("a{d}.ptr, a{d}.len", .{ i, i }) else out.print("a{d}", .{i}),
            }
        }
    }
    pub fn zigType(self: Signature, out: *text.Text) void {
        out.add("fn (");
        self.parameters(out, false, false);
        out.print(") {s}", .{self.result});
    }
    pub fn entryType(self: Signature, out: *text.Text) void {
        out.add("*const fn (");
        self.parameters(out, true, false);
        out.print(") callconv(.c) {s}", .{self.result});
    }
};

fn scalar(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int => |info| info.bits == 8 or info.bits == 16 or info.bits == 32 or info.bits == 64,
        .float => T == f32 or T == f64,
        else => false,
    };
}

pub fn parse(b: *std.Build, comptime F: type) Signature {
    if (@typeInfo(F) != .@"fn") @compileError("zev manifest signature must be a function type");
    const info = @typeInfo(F).@"fn";
    if (info.is_generic or info.is_var_args) @compileError("zev manifest rejects generic and variadic functions");
    if (info.calling_convention != .auto) @compileError("zev manifest requires an ordinary Zig function signature");
    const R = info.return_type orelse @compileError("zev manifest requires a concrete return type");
    if (comptime R != void and !scalar(R)) @compileError("zev manifest return must be void or a standard scalar");
    const params = b.allocator.alloc(Param, info.params.len) catch @panic("OOM");
    inline for (info.params, 0..) |p, i| {
        const T = p.type orelse @compileError("zev manifest requires concrete parameter types");
        if (comptime scalar(T)) {
            params[i] = .{ .name = @typeName(T), .declared_noalias = p.is_noalias };
        } else if (@typeInfo(T) == .pointer) {
            const ptr = @typeInfo(T).pointer;
            if (comptime ptr.size != .slice or ptr.sentinel_ptr != null or ptr.is_volatile or ptr.is_allowzero or
                ptr.address_space != .generic or (ptr.alignment != null and ptr.alignment.? != @alignOf(ptr.child)) or !scalar(ptr.child))
                @compileError("zev manifest requires ordinary contiguous scalar slices with default alignment");
            params[i] = .{ .name = @typeName(T), .slice = true, .constant = ptr.is_const, .child = @typeName(ptr.child), .declared_noalias = p.is_noalias };
        } else @compileError("zev manifest parameters must be standard scalars or scalar slices");
    }
    return .{ .params = params, .result = @typeName(R) };
}

pub fn validate(out: *text.Text, name: []const u8, entry: []const u8, profile: []const u8, sig: Signature) void {
    const b = out.b;
    out.print("comptime {{ if (!@hasDecl(impl, {s})) {{ @compileError({s}); }} else {{ const Expected = ", .{ text.quoted(b, entry), text.quoted(b, b.fmt("zev {s}/{s}: missing entry {s}", .{ name, profile, entry })) });
    sig.zigType(out);
    out.print("; if (@TypeOf(@field(impl, {s})) != Expected) @compileError(std.fmt.comptimePrint({s}, .{{ @typeName(Expected), @typeName(@TypeOf(@field(impl, {s}))) }})); }} }}\n", .{ text.quoted(b, entry), text.quoted(b, b.fmt("zev {s}/{s}: expected {{s}}, found {{s}}", .{ name, profile })), text.quoted(b, entry) });
}
