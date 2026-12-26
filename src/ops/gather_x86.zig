const std = @import("std");
const builtin = @import("builtin");

const avx2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
    std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

/// VPGATHER sign-extends its 32-bit offsets before scaling by the element size,
/// so every active offset must stay below 2^31. Keeping the source slice strictly
/// shorter than that also makes the `usize` -> `u32` narrowing exact.
pub const max_elements: usize = @as(usize, 1) << 31;

/// The widest gather register this target can supply for an element size.
fn chunkWidth(comptime T: type, comptime N: usize) ?usize {
    if (@typeInfo(T) != .int and @typeInfo(T) != .float) return null;
    if (@bitSizeOf(T) == 32) {
        if (N >= 8) return 8;
        if (N >= 4) return 4;
        return null;
    }
    if (@bitSizeOf(T) != 64) return null;
    if (N >= 4) return 4;
    if (N >= 2) return 2;
    return null;
}

/// True for 32-bit elements at four or more lanes and 64-bit elements at two or
/// more lanes on an AVX2 x86_64 LLVM target. Wider vectors split into chunks.
pub fn supports(comptime T: type, comptime N: usize) bool {
    if (!avx2) return false;
    return comptime chunkWidth(T, N) != null;
}

inline fn mask32(comptime W: usize, active: @Vector(W, bool)) @Vector(W, u32) {
    const all: @Vector(W, u32) = @splat(std.math.maxInt(u32));
    return @select(u32, active, all, @as(@Vector(W, u32), @splat(0)));
}

inline fn mask64(comptime W: usize, active: @Vector(W, bool)) @Vector(W, u64) {
    const all: @Vector(W, u64) = @splat(std.math.maxInt(u64));
    return @select(u64, active, all, @as(@Vector(W, u64), @splat(0)));
}

inline fn gather32(comptime T: type, comptime W: usize, src: [*]const u8, indices: @Vector(W, u32), active: @Vector(W, bool), fill: T) @Vector(W, T) {
    const Bits = @Vector(W, u32);
    const passthrough: Bits = @splat(@as(u32, @bitCast(fill)));
    return @bitCast(@extern(*const fn (Bits, [*]const u8, Bits, Bits, u8) callconv(.c) Bits, .{
        .name = if (W == 8) "llvm.x86.avx2.gather.d.d.256" else "llvm.x86.avx2.gather.d.d",
    })(passthrough, src, indices, mask32(W, active), 4));
}

inline fn gather64(comptime T: type, comptime W: usize, src: [*]const u8, indices: @Vector(W, u32), active: @Vector(W, bool), fill: T) @Vector(W, T) {
    const Bits = @Vector(W, u64);
    const passthrough: Bits = @splat(@as(u64, @bitCast(fill)));
    if (W == 4) {
        return @bitCast(@extern(*const fn (Bits, [*]const u8, @Vector(4, u32), Bits, u8) callconv(.c) Bits, .{
            .name = "llvm.x86.avx2.gather.d.q.256",
        })(passthrough, src, indices, mask64(4, active), 8));
    }
    // The 128-bit form consumes a full <4 x i32> offset register; the upper pair
    // is discarded together with the replicated inactive mask lanes.
    const padded: @Vector(4, u32) = @shuffle(u32, indices, @as(@Vector(4, u32), @splat(0)), [4]i32{ 0, 1, -1, -2 });
    return @bitCast(@extern(*const fn (Bits, [*]const u8, @Vector(4, u32), Bits, u8) callconv(.c) Bits, .{
        .name = "llvm.x86.avx2.gather.d.q",
    })(passthrough, src, padded, mask64(2, active), 8));
}

inline fn gatherChunk(comptime T: type, comptime W: usize, src: [*]const u8, indices: @Vector(W, u32), active: @Vector(W, bool), fill: T) @Vector(W, T) {
    if (comptime @bitSizeOf(T) == 32) return gather32(T, W, src, indices, active, fill);
    return gather64(T, W, src, indices, active, fill);
}

inline fn gatherChunked(comptime T: type, comptime N: usize, src: [*]const u8, narrow: @Vector(N, u32), active: @Vector(N, bool), fill: T) @Vector(N, T) {
    const W = comptime chunkWidth(T, N).?;
    if (N == W) return gatherChunk(T, W, src, narrow, active, fill);

    const blocks: [N / W]@Vector(W, u32) = @bitCast(narrow);
    var out: [N / W]@Vector(W, T) = undefined;
    inline for (0..N / W) |i| {
        // Boolean vectors stay bit-packed, so slice the lanes instead of
        // bitcasting them.
        const lanes = comptime blk: {
            var mask: [W]i32 = undefined;
            for (&mask, 0..) |*slot, j| slot.* = @intCast(i * W + j);
            break :blk mask;
        };
        out[i] = gatherChunk(T, W, src, blocks[i], @shuffle(bool, active, undefined, lanes), fill);
    }
    return @bitCast(out);
}

/// Masked AVX2 gather over `usize` offsets. Inactive lanes receive `fill` and
/// never form an address. Active offsets must be below `src.len`, and `src` must
/// hold fewer than `max_elements` elements so the narrowing stays exact.
pub inline fn gather(comptime T: type, comptime N: usize, src: []const T, indices: @Vector(N, usize), active: @Vector(N, bool), fill: T) @Vector(N, T) {
    comptime requireSupported(T, N);
    if (@inComptime()) @compileError("zev x86 gather requires runtime evaluation");

    std.debug.assert(@reduce(.And, ~active | (indices < @as(@Vector(N, usize), @splat(@min(src.len, max_elements))))));
    return gatherChunked(T, N, @ptrCast(src.ptr), @truncate(indices), active, fill);
}

/// Explicit AVX2 gather taking pre-narrowed 32-bit offsets.
pub inline fn gatherNarrow(comptime T: type, comptime N: usize, src: []const T, indices: @Vector(N, u32), active: @Vector(N, bool), fill: T) @Vector(N, T) {
    comptime requireSupported(T, N);
    if (@inComptime()) @compileError("zev x86 gather requires runtime evaluation");

    const limit: u32 = @intCast(@min(src.len, max_elements));
    std.debug.assert(@reduce(.And, !active | (indices < @as(@Vector(N, u32), @splat(limit)))));
    return gatherChunked(T, N, @ptrCast(src.ptr), indices, active, fill);
}

fn requireSupported(comptime T: type, comptime N: usize) void {
    if (@typeInfo(T) != .int and @typeInfo(T) != .float)
        @compileError("gatherAvx2 requires integer or floating elements");
    if (@bitSizeOf(T) != 32 and @bitSizeOf(T) != 64)
        @compileError("gatherAvx2 requires 32-bit or 64-bit elements");
    if (chunkWidth(T, N) == null)
        @compileError(if (@bitSizeOf(T) == 32)
            "gatherAvx2 requires at least four 32-bit lanes"
        else
            "gatherAvx2 requires at least two 64-bit lanes");
    if (builtin.cpu.arch != .x86_64 or !std.Target.x86.featureSetHas(builtin.cpu.features, .avx2))
        @compileError("gatherAvx2 requires an x86_64 target compiled with AVX2");
    if (builtin.zig_backend != .stage2_llvm)
        @compileError("gatherAvx2 requires Zig's LLVM backend (-fllvm)");
}
