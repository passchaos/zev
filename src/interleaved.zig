const std = @import("std");
const builtin = @import("builtin");

/// Packed frame/channel memory to and from vectors. These portable operations
/// preserve bits and access only the declared frames; no padding is required.
pub fn Of(comptime D: type) type {
    @setEvalBranchQuota(200_000);
    const T = D.T;
    const V = D.V;
    const N = D.N;

    return struct {
        const llvm_sse2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
            std.Target.x86.featureSetHas(builtin.cpu.features, .sse2);
        const llvm_ssse3 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
            std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
        const llvm_sse4_1 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
            std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_1);
        const llvm_avx2 = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and
            std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);

        fn requireChannels(comptime channels: usize) void {
            if (channels != 2 and channels != 3 and channels != 4 and channels != 8)
                @compileError("zev interleaved memory requires 2, 3, 4 or 8 channels");
        }

        fn start(comptime channels: usize, offset: usize, frames: usize, elements: usize) usize {
            requireChannels(channels);
            // Validate in frame units before multiplying or forming an address.
            std.debug.assert(offset <= elements / channels);
            std.debug.assert(frames <= elements / channels - offset);
            return offset * channels;
        }

        pub inline fn load(comptime channels: usize, src: []const T) [channels]V {
            return loadFull(channels, src, 0);
        }

        pub inline fn store(comptime channels: usize, dst: []T, values: [channels]V) void {
            storeFull(channels, dst, 0, values);
        }

        pub inline fn storeNarrowSat(comptime U: type, comptime channels: usize, dst: []U, values: [channels]V) void {
            const first = start(channels, 0, N, dst.len);
            const narrow_x86 = @import("interleaved/narrow_x86.zig");
            if (!@inComptime() and comptime narrow_x86.narrowSupported(T, U, N, channels)) {
                narrow_x86.storeNarrowSat(T, U, N, channels, dst.ptr + first, values);
                return;
            }

            const Narrow = D.rebind(U);
            var narrowed: [channels]Narrow.V = undefined;
            inline for (values, 0..) |value, channel| narrowed[channel] = D.narrowSat(U, value);
            Narrow.storeInterleaved(channels, dst, narrowed);
        }

        pub inline fn storeU24Le(dst: []u8, words: V) void {
            if (T != u32) @compileError("zev storeU24Le requires u32 elements");
            std.debug.assert(dst.len >= 3 * N);
            const narrow_x86 = @import("interleaved/narrow_x86.zig");
            if (!@inComptime() and comptime narrow_x86.u24Supported(N)) {
                narrow_x86.storeU24(N, dst.ptr, words);
                return;
            }

            D.rebind(u8).storeInterleaved(3, dst, .{
                @truncate(words),
                @truncate(D.shiftRight(words, 8)),
                @truncate(D.shiftRight(words, 16)),
            });
        }

        pub inline fn loadFull(comptime channels: usize, src: []const T, offset: usize) [channels]V {
            @setEvalBranchQuota(200_000);
            const first = start(channels, offset, N, src.len);
            if (!@inComptime() and comptime nativeNeon(channels)) {
                const isa = @import("intrinsics/aarch64_memory.zig");
                return if (N * @sizeOf(T) == 16) isa.loadInterleaved128(T, channels, src[first..]) else isa.loadInterleaved64(T, channels, src[first..]);
            }
            if (!@inComptime() and comptime splitWideX86(channels)) {
                const hw_lanes = if (builtin.cpu.arch == .aarch64) 16 / @sizeOf(T) else if (llvm_avx2) 32 / @sizeOf(T) else 16 / @sizeOf(T);
                const Chunk = @import("block.zig").Block(T, .{ .fixed = hw_lanes });
                const num_chunks = N / hw_lanes;
                var chunks: [channels][num_chunks]Chunk.V = undefined;
                inline for (0..num_chunks) |i| {
                    const part = Chunk.loadInterleaved(channels, src[first + i * hw_lanes * channels ..]);
                    inline for (0..channels) |channel| chunks[channel][i] = part[channel];
                }
                return @bitCast(chunks);
            }
            if (!@inComptime() and comptime nativeRgb256Avx2(channels)) {
                const x86 = @import("interleaved/x86.zig");
                const src_bytes: [*]const u8 = @ptrCast(src.ptr + first);
                const planes = if (@sizeOf(T) == 1) x86.load3x32(src_bytes) else x86.load3x16Words(src_bytes);
                return @bitCast(planes);
            }
            if (!@inComptime() and comptime nativeTranspose256Avx2(channels)) {
                const src_bytes: [*]const u8 = @ptrCast(src.ptr + first);
                return @import("interleaved/x86_avx2.zig").load256(T, channels, src_bytes);
            }
            var rows: [channels]V = undefined;
            inline for (0..channels) |row| rows[row] = D.load(src[first + row * N ..]);
            if (!@inComptime() and comptime nativeRgb128X86(channels)) {
                const x86 = @import("interleaved/x86.zig");
                const planes = if (@sizeOf(T) == 1) x86.unpack3x16(@bitCast(rows)) else x86.unpack3x8Words(@bitCast(rows));
                return @bitCast(planes);
            }
            if (!@inComptime() and comptime nativeTranspose128X86(channels)) {
                return @import("interleaved/x86_sse.zig").unpack128(T, channels, rows);
            }
            if (comptime channels != 3) return unzip(channels, rows);
            var result: [channels]V = undefined;
            inline for (0..channels) |channel| {
                const indices = comptime blk: {
                    var map: [N]usize = undefined;
                    for (&map, 0..) |*value, lane| value.* = lane * channels + channel;
                    break :blk map;
                };
                result[channel] = gatherRows(channels, rows, &indices);
            }
            return result;
        }

        pub inline fn storeFull(comptime channels: usize, dst: []T, offset: usize, values: [channels]V) void {
            @setEvalBranchQuota(200_000);
            const first = start(channels, offset, N, dst.len);
            if (!@inComptime() and comptime nativeNeon(channels)) {
                const isa = @import("intrinsics/aarch64_memory.zig");
                if (N * @sizeOf(T) == 16) isa.storeInterleaved128(T, channels, dst[first..], values) else isa.storeInterleaved64(T, channels, dst[first..], values);
                return;
            }
            if (!@inComptime() and comptime splitWideX86(channels)) {
                const hw_lanes = if (builtin.cpu.arch == .aarch64) 16 / @sizeOf(T) else if (llvm_avx2) 32 / @sizeOf(T) else 16 / @sizeOf(T);
                const Chunk = @import("block.zig").Block(T, .{ .fixed = hw_lanes });
                const num_chunks = N / hw_lanes;
                const chunks: [channels][num_chunks]Chunk.V = @bitCast(values);
                inline for (0..num_chunks) |i| {
                    var part: [channels]Chunk.V = undefined;
                    inline for (0..channels) |channel| part[channel] = chunks[channel][i];
                    Chunk.storeInterleaved(channels, dst[first + i * hw_lanes * channels ..], part);
                }
                return;
            }
            if (!@inComptime() and comptime nativeRgb128X86(channels)) {
                const x86 = @import("interleaved/x86.zig");
                const rows = if (@sizeOf(T) == 1) x86.pack3x16(@bitCast(values)) else x86.pack3x8Words(@bitCast(values));
                inline for (rows, 0..) |row, i| D.store(dst[first + i * N ..], @bitCast(row));
                return;
            }
            if (!@inComptime() and comptime nativeRgb256Avx2(channels)) {
                const x86 = @import("interleaved/x86.zig");
                const dst_bytes: [*]u8 = @ptrCast(dst.ptr + first);
                if (@sizeOf(T) == 1) x86.store3x32(dst_bytes, @bitCast(values)) else x86.store3x16Words(dst_bytes, @bitCast(values));
                return;
            }
            if (!@inComptime() and comptime nativeTranspose256Avx2(channels)) {
                const dst_bytes: [*]u8 = @ptrCast(dst.ptr + first);
                @import("interleaved/x86_avx2.zig").store256(T, channels, dst_bytes, values);
                return;
            }
            if (!@inComptime() and comptime nativeTranspose128X86(channels)) {
                const rows = @import("interleaved/x86_sse.zig").pack128(T, channels, values);
                inline for (rows, 0..) |row, i| D.store(dst[first + i * N ..], row);
                return;
            }
            if (comptime channels != 3) {
                const rows = zip(channels, values);
                inline for (0..channels) |row| D.store(dst[first + row * N ..], rows[row]);
                return;
            }
            inline for (0..channels) |row| {
                const indices = comptime blk: {
                    var map: [N]usize = undefined;
                    for (&map, 0..) |*value, lane| {
                        const packed_index = row * N + lane;
                        value.* = (packed_index % channels) * N + packed_index / channels;
                    }
                    break :blk map;
                };
                D.store(dst[first + row * N ..], gatherRows(channels, values, &indices));
            }
        }

        fn nativeNeon(comptime channels: usize) bool {
            return builtin.cpu.arch == .aarch64 and (N * @sizeOf(T) == 16 or (N * @sizeOf(T) == 8 and @sizeOf(T) < 8)) and channels <= 4 and
                std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
        }

        fn nativeRgb256Avx2(comptime channels: usize) bool {
            return channels == 3 and llvm_avx2 and N * @sizeOf(T) == 32 and (@sizeOf(T) == 1 or @sizeOf(T) == 2);
        }

        fn nativeRgb128X86(comptime channels: usize) bool {
            return channels == 3 and llvm_ssse3 and llvm_sse4_1 and N * @sizeOf(T) == 16 and (@sizeOf(T) == 1 or @sizeOf(T) == 2);
        }

        fn nativeTranspose256Avx2(comptime channels: usize) bool {
            return llvm_avx2 and N * @sizeOf(T) == 32 and (channels != 3 or @sizeOf(T) >= 4);
        }

        fn nativeTranspose128X86(comptime channels: usize) bool {
            return llvm_sse2 and N * @sizeOf(T) == 16 and (channels != 3 or @sizeOf(T) >= 4);
        }

        fn splitWideX86(comptime channels: usize) bool {
            const llvm_neon = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .aarch64 and
                std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
            if (llvm_neon) return N * @sizeOf(T) > 16;
            if (!llvm_sse2) return false;
            const hw_bytes: usize = if (llvm_avx2) 32 else 16;
            if (N * @sizeOf(T) <= hw_bytes) return false;
            return channels != 3 or @sizeOf(T) >= 4 or (llvm_ssse3 and llvm_sse4_1);
        }

        inline fn unzip(comptime rows: usize, values: [rows]V) [rows]V {
            if (comptime rows == 1) return values;
            var even: [rows / 2]V = undefined;
            var odd: [rows / 2]V = undefined;
            inline for (0..rows / 2) |i| {
                even[i] = D.deinterleaveEven(values[i * 2], values[i * 2 + 1]);
                odd[i] = D.deinterleaveOdd(values[i * 2], values[i * 2 + 1]);
            }
            const left = unzip(rows / 2, even);
            const right = unzip(rows / 2, odd);
            var result: [rows]V = undefined;
            inline for (0..rows / 2) |i| {
                result[i * 2] = left[i];
                result[i * 2 + 1] = right[i];
            }
            return result;
        }

        inline fn zip(comptime rows: usize, values: [rows]V) [rows]V {
            if (comptime rows == 1) return values;
            var even: [rows / 2]V = undefined;
            var odd: [rows / 2]V = undefined;
            inline for (0..rows / 2) |i| {
                even[i] = values[i * 2];
                odd[i] = values[i * 2 + 1];
            }
            const left = zip(rows / 2, even);
            const right = zip(rows / 2, odd);
            var result: [rows]V = undefined;
            inline for (0..rows / 2) |i| {
                result[i * 2] = D.interleaveLow(left[i], right[i]);
                result[i * 2 + 1] = D.interleaveHigh(left[i], right[i]);
            }
            return result;
        }

        inline fn gatherRows(comptime rows: usize, values: [rows]V, comptime indices: []const usize) V {
            @setEvalBranchQuota(200_000);
            if (comptime rows == 1) {
                const map = comptime blk: {
                    var result: [N]i32 = @splat(0);
                    for (indices, 0..) |index, lane| result[lane] = @intCast(index);
                    break :blk result;
                };
                return @shuffle(T, values[0], undefined, map);
            }
            const cut = (rows / 2) * N;
            const left_count = comptime blk: {
                var count: usize = 0;
                for (indices) |index| count += @intFromBool(index < cut);
                break :blk count;
            };
            const right_count = indices.len - left_count;
            const left_indices = comptime blk: {
                var result: [left_count]usize = undefined;
                var next: usize = 0;
                for (indices) |index| if (index < cut) {
                    result[next] = index;
                    next += 1;
                };
                break :blk result;
            };
            const right_indices = comptime blk: {
                var result: [right_count]usize = undefined;
                var next: usize = 0;
                for (indices) |index| if (index >= cut) {
                    result[next] = index - cut;
                    next += 1;
                };
                break :blk result;
            };
            if (comptime right_count == 0) return gatherRows(rows / 2, values[0 .. rows / 2].*, &left_indices);
            if (comptime left_count == 0) return gatherRows(rows - rows / 2, values[rows / 2 ..].*, &right_indices);
            const left = gatherRows(rows / 2, values[0 .. rows / 2].*, &left_indices);
            const right = gatherRows(rows - rows / 2, values[rows / 2 ..].*, &right_indices);
            const map = comptime blk: {
                var result: [N]i32 = @splat(0);
                var li: i32 = 0;
                var ri: i32 = 0;
                for (indices, 0..) |index, lane| {
                    if (index < cut) {
                        result[lane] = li;
                        li += 1;
                    } else {
                        result[lane] = ~ri;
                        ri += 1;
                    }
                }
                break :blk result;
            };
            return @shuffle(T, left, right, map);
        }

        pub inline fn loadTailOr(comptime channels: usize, src: []const T, offset: usize, frames: usize, fill: [channels]T) [channels]V {
            @setEvalBranchQuota(200_000);
            std.debug.assert(frames > 0 and frames < N);
            const first = start(channels, offset, frames, src.len);
            if (comptime N == 1) return loadFull(channels, src, offset);
            const tail_x86 = @import("interleaved/tail_x86.zig");
            if (!@inComptime() and comptime tail_x86.supported(T, N)) {
                return tail_x86.loadTailOr(T, N, channels, src.ptr + first, frames, fill);
            }
            const tail_aarch64 = @import("interleaved/tail_aarch64.zig");
            if (!@inComptime() and comptime tail_aarch64.supported(T, N)) {
                return tail_aarch64.loadTailOr(T, N, channels, src.ptr + first, frames, fill);
            }
            const Half = @import("block.zig").Block(T, .{ .fixed = N / 2 });
            const low_frames = @min(frames, N / 2);
            const low = if (low_frames == N / 2) Half.loadInterleaved(channels, src[first..]) else Half.Tail.loadInterleavedOr(.{ .offset = 0, .len = low_frames }, channels, src[first..], fill);
            var high: [channels]Half.V = undefined;
            if (frames > N / 2) {
                high = Half.Tail.loadInterleavedOr(.{ .offset = 0, .len = frames - N / 2 }, channels, src[first + N / 2 * channels ..], fill);
            } else inline for (0..channels) |channel| high[channel] = Half.splat(fill[channel]);
            var result: [channels]V = undefined;
            const joined = comptime blk: {
                var map: [N]i32 = undefined;
                for (0..N) |lane| map[lane] = if (lane < N / 2) @intCast(lane) else ~@as(i32, @intCast(lane - N / 2));
                break :blk map;
            };
            inline for (0..channels) |channel| {
                result[channel] = @shuffle(T, low[channel], high[channel], joined);
            }
            return result;
        }

        pub inline fn storeTail(comptime channels: usize, dst: []T, offset: usize, frames: usize, values: [channels]V) void {
            @setEvalBranchQuota(200_000);
            std.debug.assert(frames > 0 and frames < N);
            const first = start(channels, offset, frames, dst.len);
            if (comptime N == 1) {
                storeFull(channels, dst, offset, values);
                return;
            }
            const tail_x86 = @import("interleaved/tail_x86.zig");
            if (!@inComptime() and comptime tail_x86.supported(T, N)) {
                tail_x86.storeTail(T, N, channels, dst.ptr + first, frames, values);
                return;
            }
            const tail_aarch64 = @import("interleaved/tail_aarch64.zig");
            if (!@inComptime() and comptime tail_aarch64.supported(T, N)) {
                tail_aarch64.storeTail(T, N, channels, dst.ptr + first, frames, values);
                return;
            }
            const Half = @import("block.zig").Block(T, .{ .fixed = N / 2 });
            const lower = comptime blk: {
                var map: [N / 2]i32 = undefined;
                for (&map, 0..) |*index, lane| index.* = @intCast(lane);
                break :blk map;
            };
            var low: [channels]Half.V = undefined;
            inline for (0..channels) |channel| low[channel] = @shuffle(T, values[channel], undefined, lower);
            const low_frames = @min(frames, N / 2);
            if (low_frames == N / 2) Half.storeInterleaved(channels, dst[first..], low) else Half.Tail.storeInterleaved(.{ .offset = 0, .len = low_frames }, channels, dst[first..], low);
            if (frames <= N / 2) return;
            const upper = comptime blk: {
                var map: [N / 2]i32 = undefined;
                for (&map, 0..) |*index, lane| index.* = @intCast(N / 2 + lane);
                break :blk map;
            };
            var high: [channels]Half.V = undefined;
            inline for (0..channels) |channel| high[channel] = @shuffle(T, values[channel], undefined, upper);
            Half.Tail.storeInterleaved(.{ .offset = 0, .len = frames - N / 2 }, channels, dst[first + N / 2 * channels ..], high);
        }
    };
}
