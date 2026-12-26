//! Exported gather kernels used by `tools/check_gather_codegen.py`.
//!
//! Each symbol mirrors one public entry so the disassembly audit can prove the
//! emitted code stays inside the target feature set on every profile: the
//! explicit `VPGATHER` form is only instantiated where AVX2 exists, and the
//! portable `Block.gather` loop must never reach a gather instruction.

const std = @import("std");
const z = @import("zev");

fn Explicit(comptime T: type, comptime N: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        pub fn run(src: [*]const T, len: usize, idx: *const [N]u32, bits: u64, fill: T, out: *D.V) callconv(.c) void {
            if (comptime D.gather_avx2_supported) {
                out.* = D.gatherAvx2(src[0..len], idx.*, D.Mask.fromBits(bits), fill);
            } else {
                // Profiles without AVX2 keep the same symbol on the portable
                // path so the audit still covers every export.
                var wide: [N]usize = undefined;
                inline for (0..N) |i| wide[i] = idx[i];
                out.* = D.gather(src[0..len], wide, D.Mask.fromBits(bits), fill);
            }
        }
        pub const label = "g_explicit_" ++ @typeName(T) ++ "x" ++ std.fmt.comptimePrint("{d}", .{N});
    };
}

fn Portable(comptime T: type, comptime N: usize) type {
    const D = z.Block(T, .{ .fixed = N });
    return struct {
        pub fn run(src: [*]const T, len: usize, idx: *const [N]usize, bits: u64, fill: T, out: *D.V) callconv(.c) void {
            out.* = D.gather(src[0..len], idx.*, D.Mask.fromBits(bits), fill);
        }
        pub const label = "g_portable_" ++ @typeName(T) ++ "x" ++ std.fmt.comptimePrint("{d}", .{N});
    };
}

fn decl(comptime T: type, comptime N: usize) void {
    @export(&Explicit(T, N).run, .{ .name = Explicit(T, N).label });
    @export(&Portable(T, N).run, .{ .name = Portable(T, N).label });
}

comptime {
    decl(u32, 4);
    decl(u32, 8);
    decl(i32, 8);
    decl(f32, 8);
    decl(f32, 4);
    decl(u64, 2);
    decl(u64, 4);
    decl(i64, 4);
    decl(f64, 4);
    decl(f64, 2);
    decl(u32, 16);
}
