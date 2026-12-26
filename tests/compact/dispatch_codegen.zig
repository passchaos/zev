//! Exported public-dispatch compact/expand kernels used by
//! `tools/check_compact_network_codegen.py`.
//!
//! These symbols instantiate the public `Block` entry points, so the audit also
//! covers the grouped expansion backend and every earlier backend the dispatch
//! prefers. It asserts the feature set and that a vector register operand survives
//! at every lane count; leaf-ness is asserted separately by the isolated
//! network fixture, because the pre-existing dword/qword expansion blocks carry
//! a cold out-of-line page-edge helper.

const std = @import("std");
const z = @import("zev");

const types = [_]type{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 };
const lanes = [_]usize{ 1, 2, 4, 8, 16, 32, 64 };

fn Kernels(comptime T: type, comptime N: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        pub fn compress(value: *const [N]T, bits: u64, out: *[N]T) callconv(.c) void {
            out.* = @bitCast(D.compress(D.Mask.fromBits(bits), @as(D.V, @bitCast(value.*))));
        }
        pub fn store(dst: [*]T, capacity: usize, value: *const [N]T, bits: u64) callconv(.c) usize {
            return D.compressStore(dst[0..capacity], D.Mask.fromBits(bits), @as(D.V, @bitCast(value.*)));
        }
        pub fn expand(value: *const [N]T, bits: u64, fill: T, out: *[N]T) callconv(.c) void {
            out.* = @bitCast(D.expand(D.Mask.fromBits(bits), @as(D.V, @bitCast(value.*)), fill));
        }
        pub fn load(src: [*]const T, len: usize, bits: u64, fill: T, out: *[N]T) callconv(.c) void {
            out.* = @bitCast(D.expandLoad(src[0..len], D.Mask.fromBits(bits), fill));
        }
    };
}

fn decl(comptime T: type, comptime N: usize) void {
    const K = Kernels(T, N);
    const stem = @typeName(T) ++ "x" ++ std.fmt.comptimePrint("{d}", .{N});
    @export(&K.compress, .{ .name = "b_" ++ stem ++ "_compress" });
    @export(&K.store, .{ .name = "b_" ++ stem ++ "_store" });
    @export(&K.expand, .{ .name = "b_" ++ stem ++ "_expand" });
    @export(&K.load, .{ .name = "b_" ++ stem ++ "_load" });
}

comptime {
    @setEvalBranchQuota(120_000);
    for (types) |T| {
        for (lanes) |N| {
            if (N * @sizeOf(T) <= 512) decl(T, N);
        }
    }
}
