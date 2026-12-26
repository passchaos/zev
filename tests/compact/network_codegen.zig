//! Exported compact/expand kernels used by
//! `tools/check_compact_network_codegen.py`.
//!
//! Imports only the target-neutral network backend so the object can be built
//! without the public module, which lets the audit assert that every one of the
//! 280 (element, lane count, entry) combinations is a leaf function: an
//! out-of-line `memcpy` or `popcount` call would otherwise slip in on the
//! `baseline` profile, which has neither a byte shuffle nor `popcnt`.

const std = @import("std");
const net = @import("net");

const types = [_]type{ u8, i8, u16, i16, u32, i32, u64, i64, f32, f64 };
const lanes = [_]usize{ 1, 2, 4, 8, 16, 32, 64 };

fn Kernels(comptime T: type, comptime N: usize) type {
    return struct {
        pub fn compress(value: *const [N]T, bits: u64, out: *[N]T) callconv(.c) void {
            out.* = net.compress(T, N, value.*, @truncate(bits));
        }
        pub fn store(dst: [*]T, capacity: usize, value: *const [N]T, bits: u64) callconv(.c) usize {
            return net.store(T, N, dst[0..capacity], value.*, @truncate(bits));
        }
        pub fn expand(value: *const [N]T, bits: u64, fill: T, out: *[N]T) callconv(.c) void {
            if (comptime !net.supportedExpand(T, N)) return;
            out.* = net.expand(T, N, value.*, @truncate(bits), fill);
        }
        pub fn load(src: [*]const T, len: usize, bits: u64, fill: T, out: *[N]T) callconv(.c) void {
            if (comptime !net.supportedExpand(T, N)) return;
            out.* = net.load(T, N, src[0..len], @truncate(bits), fill);
        }
    };
}

fn decl(comptime T: type, comptime N: usize) void {
    const K = Kernels(T, N);
    const stem = "n_" ++ @typeName(T) ++ "x" ++ std.fmt.comptimePrint("{d}", .{N});
    if (comptime net.supported(T, N)) @export(&K.compress, .{ .name = stem ++ "_compress" });
    if (comptime net.supportedStore(T, N)) @export(&K.store, .{ .name = stem ++ "_store" });
    if (comptime net.supportedExpand(T, N)) {
        @export(&K.expand, .{ .name = stem ++ "_expand" });
        @export(&K.load, .{ .name = stem ++ "_load" });
    }
}

comptime {
    @setEvalBranchQuota(120_000);
    for (types) |T| {
        for (lanes) |N| {
            if (N * @sizeOf(T) <= 512) decl(T, N);
        }
    }
}
