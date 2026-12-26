//! Prints which backend claims each (element type, lane count) pair.
//!
//! Mirrors the dispatch order in `src/ops.zig` (compress/expand) and
//! `src/block.zig` (`compressStore`), so the printed matrix is the coverage the
//! public entry points actually reach. Each backend is passed as its own module
//! so the probe needs no public API:
//!
//!     zig run -O ReleaseFast -mcpu=<profile> \
//!       --dep wide --dep word --dep avx2 --dep sse --dep expand --dep network --dep group \
//!       -Mroot=tests/compact/backend_matrix.zig \
//!       -Mwide=src/ops/compact_wide_x86.zig -Mword=src/ops/compact_word_x86.zig \
//!       -Mavx2=src/ops/compact_x86.zig -Msse=src/ops/compact_sse_x86.zig \
//!       -Mexpand=src/ops/expand_x86.zig -Mnetwork=src/ops/compact_network_x86.zig \
//!       -Mgroup=src/ops/expand_group_x86.zig
const std = @import("std");
const compact_wide = @import("ops/compact_wide_x86.zig");
const compact_word = @import("ops/compact_word_x86.zig");
const compact_x86 = @import("ops/compact_x86.zig");
const compact_sse = @import("ops/compact_sse_x86.zig");
const expand_x86 = @import("ops/expand_x86.zig");
const network = @import("ops/compact_network_x86.zig");
const group = @import("ops/expand_group_x86.zig");

const types = [_]type{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 };
const lanes = [_]usize{ 1, 2, 4, 8, 16, 32, 64 };

fn compressBackend(comptime T: type, comptime N: usize) []const u8 {
    if (comptime compact_wide.supportsBlock(T, N)) return "wide";
    if (comptime compact_word.supported(T, N)) return "word";
    if (comptime compact_x86.supported(T, N)) return "avx2";
    if (comptime compact_sse.supported(T, N)) return "sse";
    if (comptime network.supported(T, N)) return "network";
    return "scalar";
}

fn storeBackend(comptime T: type, comptime N: usize) []const u8 {
    if (comptime !network.supportedStore(T, N)) return "scalar";
    if (comptime compact_wide.supportsBlock(T, N)) return "wide";
    return "network";
}

fn expandBackend(comptime T: type, comptime N: usize) []const u8 {
    if (comptime expand_x86.supported(T, N)) return "table";
    if (comptime compact_sse.supported(T, N)) return "sse";
    if (comptime group.supported(T, N)) return "group";
    if (comptime network.supportedExpand(T, N)) return "network";
    return "scalar";
}

pub fn main() void {
    @setEvalBranchQuota(200_000);
    inline for (types) |T| {
        inline for (lanes) |N| {
            if (N * @sizeOf(T) > 512) continue;
            const c = compressBackend(T, N);
            const s = storeBackend(T, N);
            const e = expandBackend(T, N);
            std.debug.print("{s} x{d} compress={s} store={s} expand={s}\n", .{ @typeName(T), N, c, s, e });
        }
    }
    var scalar_compress: usize = 0;
    var scalar_store: usize = 0;
    var scalar_expand: usize = 0;
    var total: usize = 0;
    inline for (types) |T| {
        inline for (lanes) |N| {
            if (N * @sizeOf(T) > 512) continue;
            total += 1;
            if (comptime std.mem.eql(u8, compressBackend(T, N), "scalar")) scalar_compress += 1;
            if (comptime std.mem.eql(u8, storeBackend(T, N), "scalar")) scalar_store += 1;
            if (comptime std.mem.eql(u8, expandBackend(T, N), "scalar")) scalar_expand += 1;
        }
    }
    std.debug.print("scalar: compress={d}/{d} store={d}/{d} expand={d}/{d}\n", .{ scalar_compress, total, scalar_store, total, scalar_expand, total });
}
