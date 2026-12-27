const std = @import("std");
const masks = @import("mask.zig");

test {
    _ = @import("ops/compact_network_tests.zig");
    _ = @import("ops/compact_qword_tests.zig");
    _ = @import("mask_tests.zig");
}

/// Every explicit width is an element count.
pub const Width = union(enum) { native, cap: usize, fixed: usize };

pub fn requireElement(comptime Element: type) void {
    if (Element != u8 and Element != i8 and Element != u16 and Element != i16 and
        Element != u32 and Element != i32 and Element != u64 and Element != i64 and
        Element != f32 and Element != f64)
        @compileError("zev elements must be u8/i8/u16/i16/u32/i32/u64/i64/f32/f64");
}

fn floorPowerOfTwo(comptime n: usize) usize {
    var result: usize = 1;
    while (result <= n / 2) result *= 2;
    return result;
}

fn laneCount(comptime Element: type, comptime width: Width) usize {
    @setEvalBranchQuota(10_000);
    requireElement(Element);
    switch (width) {
        .fixed => |fixed| {
            if (fixed == 0 or fixed > 64 or fixed & (fixed - 1) != 0)
                @compileError("zev fixed width must be a power of two from 1 through 64");
            return fixed;
        },
        else => {},
    }
    const native = floorPowerOfTwo(@min(std.simd.suggestVectorLength(Element) orelse 1, 512 / @bitSizeOf(Element)));
    return switch (width) {
        .native => native,
        .cap => |cap| if (cap == 0) @compileError("zev cap must be positive") else floorPowerOfTwo(@min(native, cap)),
        .fixed => unreachable,
    };
}

/// A zero-state namespace over Zig's native vector type.
pub fn Block(comptime Element: type, comptime width: Width) type {
    const lanes = laneCount(Element, width);
    return struct {
        const Self = @This();
        pub const T = Element;
        pub const N = lanes;
        pub const V = @Vector(N, T);
        pub const Mask = masks.Of(Self);
        /// Experimental descriptor-scoped four-qword carrier; not the legacy Mask.
        pub const MaskAvx2 = masks.QwordAvx2(Self);
        pub const Indices = @Vector(N, usize);
        const ops = @import("ops.zig").Of(Self);
        pub const popCount = ops.popCount;
        pub const clz = ops.clz;
        pub const ctz = ops.ctz;
        pub const byteSwap = ops.byteSwap;
        pub const bitReverse = ops.bitReverse;
        pub const shiftLeft = ops.shiftLeft;
        pub const shiftRight = ops.shiftRight;
        pub const rotateLeft = ops.rotateLeft;
        pub const rotateRight = ops.rotateRight;
        pub const saturatingAdd = ops.saturatingAdd;
        pub const saturatingSub = ops.saturatingSub;
        pub const saturatingAbs = ops.saturatingAbs;
        pub const fusedMulAdd = ops.fusedMulAdd;
        pub const sqrt = ops.sqrt;
        pub const floor = ops.floor;
        pub const ceil = ops.ceil;
        pub const trunc = ops.trunc;
        pub const round = ops.round;
        pub const minNumber = ops.minNumber;
        pub const maxNumber = ops.maxNumber;
        pub const wideningMul = ops.wideningMul;
        pub const pairwiseWideningAdd = ops.pairwiseWideningAdd;
        pub const interleaveLow = ops.interleaveLow;
        pub const interleaveHigh = ops.interleaveHigh;
        pub const deinterleaveEven = ops.deinterleaveEven;
        pub const deinterleaveOdd = ops.deinterleaveOdd;
        pub const compress = ops.compress;
        pub const expand = ops.expand;
        pub const insertAndShiftRight = ops.insertAndShiftRight;
        pub const expandLoad = ops.expandLoad;
        const integer_ops = @import("ops/integer.zig").Of(Self);
        pub const mulHigh = integer_ops.mulHigh;
        pub const mulQ15RoundSat = integer_ops.mulQ15RoundSat;
        pub const mulAddPairs = integer_ops.mulAddPairs;
        pub const averageFloor = integer_ops.averageFloor;
        pub const averageCeil = integer_ops.averageCeil;
        const lookup_ops = @import("ops/lookup.zig").Of(Self);
        pub const tableLookup = lookup_ops.tableLookup;
        pub const tableLookup2 = lookup_ops.tableLookup2;
        const numeric_ops = @import("ops/numeric.zig").Of(Self);
        pub const roundTiesEven = numeric_ops.roundTiesEven;
        pub const intToFloat = numeric_ops.intToFloat;
        pub const floatToIntSat = numeric_ops.floatToIntSat;
        const interleaved = @import("interleaved.zig").Of(Self);
        pub const loadInterleaved = interleaved.load;
        pub const storeInterleaved = interleaved.store;
        /// Saturates each channel to a narrower integer U.
        /// Writes exactly N * channels elements at the start of dst.
        pub const storeInterleavedNarrowSat = interleaved.storeNarrowSat;
        /// Writes the low 24 bits of each u32 in little-endian order.
        /// Writes exactly 3 * N bytes at the start of dst.
        pub const storeU24Le = interleaved.storeU24Le;

        pub fn rebind(comptime U: type) type {
            return Block(U, .{ .fixed = N });
        }

        pub fn repartition(comptime U: type) type {
            requireElement(U);
            if (N * @bitSizeOf(T) % @bitSizeOf(U) != 0)
                @compileError("zev repartition requires an integral element count");
            return Block(U, .{ .fixed = N * @bitSizeOf(T) / @bitSizeOf(U) });
        }

        pub inline fn splat(value: T) V {
            return @splat(value);
        }

        pub inline fn eq(a: V, b: V) Mask {
            return Mask.wrap(a == b);
        }
        pub inline fn ne(a: V, b: V) Mask {
            return Mask.wrap(a != b);
        }
        inline fn useUnsignedBiasX86() bool {
            const builtin = @import("builtin");
            if (builtin.cpu.arch != .x86_64 or builtin.zig_backend != .stage2_llvm) return false;
            if (N * @bitSizeOf(T) < 128) return false;
            if (T == u8 or T == u16) return !std.Target.x86.featureSetHas(builtin.cpu.features, .avx512bw);
            if (T == u32) return !std.Target.x86.featureSetHas(builtin.cpu.features, .avx512f);
            return false;
        }
        pub inline fn lt(a: V, b: V) Mask {
            if (!@inComptime() and comptime useUnsignedBiasX86()) {
                const Signed = @Int(.signed, @bitSizeOf(T));
                const msb: V = @splat(@as(T, 1) << (@bitSizeOf(T) - 1));
                return Mask.wrap(@as(@Vector(N, Signed), @bitCast(a +% msb)) < @as(@Vector(N, Signed), @bitCast(b +% msb)));
            }
            return Mask.wrap(a < b);
        }
        pub inline fn le(a: V, b: V) Mask {
            return Mask.wrap(a <= b);
        }
        pub inline fn gt(a: V, b: V) Mask {
            if (!@inComptime() and comptime useUnsignedBiasX86()) {
                const Signed = @Int(.signed, @bitSizeOf(T));
                const msb: V = @splat(@as(T, 1) << (@bitSizeOf(T) - 1));
                return Mask.wrap(@as(@Vector(N, Signed), @bitCast(a +% msb)) > @as(@Vector(N, Signed), @bitCast(b +% msb)));
            }
            return Mask.wrap(a > b);
        }
        pub inline fn ge(a: V, b: V) Mask {
            return Mask.wrap(a >= b);
        }
        pub inline fn select(mask: Mask, yes: V, no: V) V {
            return mask.select(yes, no);
        }

        /// Only element alignment is required. The slice must contain N elements.
        pub inline fn load(src: []const T) V {
            return src[0..N].*;
        }

        pub inline fn store(dst: []T, value: V) void {
            dst[0..N].* = value;
        }

        /// Write N + 1 elements, inserting at position and retaining every
        /// source lane. Position may range from zero (prepend) to N (append).
        pub inline fn storeWithInsert(dst: []T, value: V, position: usize, inserted: T) void {
            std.debug.assert(position <= N);
            const out = dst[0 .. N + 1];
            const insert_x86 = @import("ops/insert_x86.zig");
            if (!@inComptime() and comptime insert_x86.supportsStore(T, N)) {
                insert_x86.store(T, N, out, value, position, inserted);
                return;
            }
            const insert_aarch64 = @import("ops/insert_aarch64.zig");
            if (!@inComptime() and comptime insert_aarch64.supportsStore(T, N)) {
                insert_aarch64.store(T, N, out, value, position, inserted);
                return;
            }
            if (position == N) {
                store(out, value);
                out[N] = inserted;
                return;
            }
            store(out[1..], value);
            if (position == 0) out[0] = inserted else store(out, insertAndShiftRight(value, @intCast(position), inserted));
        }

        pub const Full = struct {
            offset: usize,
            pub inline fn load(self: Full, src: []const T) V {
                return Self.load(src[self.offset..]);
            }
            pub inline fn store(self: Full, dst: []T, value: V) void {
                Self.store(dst[self.offset..], value);
            }

            /// offset is a frame index; src contains packed channel elements.
            pub inline fn loadInterleaved(self: Full, comptime channels: usize, src: []const T) [channels]V {
                return interleaved.loadFull(channels, src, self.offset);
            }

            pub inline fn storeInterleaved(self: Full, comptime channels: usize, dst: []T, values: [channels]V) void {
                interleaved.storeFull(channels, dst, self.offset, values);
            }
        };

        pub const Tail = struct {
            offset: usize,
            len: usize,

            /// Reads exactly len elements. Fill does not suppress later arithmetic.
            pub inline fn loadOr(self: Tail, src: []const T, fill: T) V {
                std.debug.assert(self.len > 0 and self.len < N);
                const slice = src[self.offset..][0..self.len];
                const tail_x86 = @import("ops/tail_x86.zig");
                if (!@inComptime() and comptime tail_x86.supported(T, N)) {
                    return tail_x86.loadOr(T, N, slice, fill);
                }
                const tail_aarch64 = @import("ops/tail_aarch64.zig");
                if (!@inComptime() and comptime tail_aarch64.supported(T, N)) {
                    return tail_aarch64.loadOr(T, N, slice, fill);
                }
                var result: [N]T = @splat(fill);
                @memcpy(result[0..self.len], slice);
                return result;
            }

            /// Writes exactly len elements, leaving adjacent elements untouched.
            pub inline fn store(self: Tail, dst: []T, value: V) void {
                std.debug.assert(self.len > 0 and self.len < N);
                const slice = dst[self.offset..][0..self.len];
                const tail_x86 = @import("ops/tail_x86.zig");
                if (!@inComptime() and comptime tail_x86.supported(T, N)) {
                    tail_x86.store(T, N, slice, value);
                    return;
                }
                const tail_aarch64 = @import("ops/tail_aarch64.zig");
                if (!@inComptime() and comptime tail_aarch64.supported(T, N)) {
                    tail_aarch64.store(T, N, slice, value);
                    return;
                }
                const values: [N]T = value;
                @memcpy(slice, values[0..self.len]);
            }

            /// Fill is per channel; inactive lanes never read packed elements.
            pub inline fn loadInterleavedOr(self: Tail, comptime channels: usize, src: []const T, fill: [channels]T) [channels]V {
                return interleaved.loadTailOr(channels, src, self.offset, self.len, fill);
            }

            pub inline fn storeInterleaved(self: Tail, comptime channels: usize, dst: []T, values: [channels]V) void {
                interleaved.storeTail(channels, dst, self.offset, self.len, values);
            }

            pub inline fn active(self: Tail) Mask {
                const tail_x86 = @import("ops/tail_x86.zig");
                if (!@inComptime() and comptime tail_x86.supportsActive(N)) {
                    return Mask.wrap(tail_x86.active(N, self.len));
                }
                const tail_aarch64 = @import("ops/tail_aarch64.zig");
                if (!@inComptime() and comptime tail_aarch64.supportsActive(N)) {
                    return Mask.wrap(tail_aarch64.active(N, self.len));
                }
                const iota = comptime blk: {
                    var arr: [N]i8 = undefined;
                    for (&arr, 0..) |*slot, i| slot.* = @intCast(i);
                    break :blk @as(@Vector(N, i8), arr);
                };
                const clamped: i8 = @intCast(@min(self.len, N));
                return Mask.wrap(iota < @as(@Vector(N, i8), @splat(clamped)));
            }
        };

        pub const Chunks = struct {
            len: usize,
            offset: usize = 0,

            pub inline fn full(self: *Chunks) ?Full {
                if (self.len - self.offset < N) return null;
                const result: Full = .{ .offset = self.offset };
                self.offset += N;
                return result;
            }

            /// Call after exhausting full(). The remainder is delivered once.
            pub inline fn tail(self: *Chunks) ?Tail {
                const remaining = self.len - self.offset;
                std.debug.assert(remaining < N);
                if (remaining == 0) return null;
                const result: Tail = .{ .offset = self.offset, .len = remaining };
                self.offset = self.len;
                return result;
            }
        };

        pub inline fn chunks(len: usize) Chunks {
            return .{ .len = len };
        }

        /// Stable compaction. The destination must have at least mask.count() elements.
        pub inline fn compressStore(dst: []T, mask: Mask, value: V) usize {
            const wide = @import("ops/compact_wide_x86.zig");
            if (!@inComptime() and comptime wide.supportsBlock(T, N))
                return wide.store(T, N, dst, value, @truncate(mask.toBits()));
            const word = @import("ops/compact_word_x86.zig");
            if (!@inComptime() and comptime word.supported(T, N))
                return word.store(T, N, dst, value, @truncate(mask.toBits()));
            const x86 = @import("ops/compact_x86.zig");
            if (!@inComptime() and comptime x86.supported(T, N))
                return x86.tryStore(T, N, dst, mask.lanes, value) orelse unreachable;
            const sse = @import("ops/compact_sse_x86.zig");
            if (!@inComptime() and comptime sse.supported(T, N))
                return sse.store(T, N, dst, value, @truncate(mask.toBits()));
            const aarch64 = @import("ops/compact_aarch64.zig");
            if (!@inComptime() and comptime aarch64.supported(T, N))
                return aarch64.store(T, N, dst, value, @truncate(mask.toBits()));
            const network = @import("ops/compact_network_x86.zig");
            if (!@inComptime() and comptime network.supportedStore(T, N))
                return network.store(T, N, dst, value, @truncate(mask.toBits()));
            std.debug.assert(dst.len >= mask.count());
            const selected: [N]bool = mask.lanes;
            const values: [N]T = value;
            var written: usize = 0;
            for (0..N) |i| {
                if (selected[i]) {
                    dst.ptr[written] = values[i];
                    written += 1;
                }
            }
            return written;
        }

        /// Opt in to the experimental exact AVX2 qword backend. No padding is
        /// required. This is not an unconditional performance improvement.
        pub inline fn compressStoreAvx2(dst: []T, mask: Mask, value: V) usize {
            const qword = @import("ops/compact_qword_x86.zig");
            if (comptime !qword.supported(T, N))
                @compileError("compressStoreAvx2 requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
            if (@inComptime()) return compressStore(dst, mask, value);
            return qword.store(T, dst, value, @truncate(mask.toBits()));
        }

        /// Opt in to register-only AVX2 qword compaction with a positive-zero
        /// suffix. The portable/default compress implementation is unchanged.
        pub inline fn compressAvx2(mask: Mask, value: V) V {
            const qword = @import("ops/compact_qword_x86.zig");
            if (comptime !qword.supported(T, N))
                @compileError("compressAvx2 requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
            if (@inComptime()) return compress(mask, value);
            return qword.compress(T, value, @truncate(mask.toBits()));
        }

        /// Experimental constructor-aware qword mask; no existing Mask layout change.
        pub inline fn compressMaskAvx2(mask: MaskAvx2, value: V) V {
            const qword = @import("ops/compact_qword_x86.zig");
            if (comptime !qword.supported(T, N)) @compileError("compressMaskAvx2 requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
            if (@inComptime()) return compress(mask.toMask(), value);
            return qword.compressBits(T, value, @truncate(mask.toBits()));
        }
        /// Exact prefix store for MaskAvx2. No padding or writable suffix required.
        pub inline fn compressStoreMaskAvx2(dst: []T, mask: MaskAvx2, value: V) usize {
            const qword = @import("ops/compact_qword_x86.zig");
            if (comptime !qword.supported(T, N)) @compileError("compressStoreMaskAvx2 requires four u64/i64/f64 lanes and LLVM AVX2 + POPCNT");
            if (@inComptime()) return compressStore(dst, mask.toMask(), value);
            return qword.storeBits(T, dst, value, @truncate(mask.toBits()));
        }

        /// Opt in to exact NEON byte compaction. The destination must have
        /// at least mask.count() elements. No padding is required.
        pub inline fn compressStoreNeon(dst: []T, mask: Mask, value: V) usize {
            if (comptime !@import("ops/compact_neon.zig").supported(T, N))
                @compileError("compressStoreNeon requires 16 byte lanes and a little-endian AArch64 LLVM target with NEON");
            return @import("ops/compact_neon.zig").store(T, dst, mask.lanes, value);
        }

        /// Indices are element offsets. Inactive lanes never form an address.
        /// This stays portable: measured `VPGATHER` is 2.77x faster on a
        /// Raptor Cove P-core yet 0.68x on a Gracemont E-core for eight u32
        /// lanes, and slower still for 64-bit lanes, so the vector entry is
        /// an explicit opt-in (`gatherAvx2`) rather than the default.
        pub inline fn gather(src: []const T, indices: Indices, active: Mask, fill: T) V {
            const selected: [N]bool = active.lanes;
            const offsets: [N]usize = indices;
            var result: [N]T = @splat(fill);
            for (0..N) |i| if (selected[i]) {
                std.debug.assert(offsets[i] < src.len);
                result[i] = src.ptr[offsets[i]];
            };
            return result;
        }

        /// True when `gatherAvx2` is available for this element type and lane
        /// count, so callers can gate the opt-in without instantiating it.
        pub const gather_avx2_supported: bool = @import("ops/gather_x86.zig").supports(T, N);

        /// Opt in to the AVX2 gather for 32-bit elements at four or more lanes
        /// and 64-bit elements at two or more lanes. Active element offsets must
        /// be below src.len and below 2^31. Inactive lanes retain fill and
        /// perform no memory access. This is not an unconditional improvement.
        pub inline fn gatherAvx2(src: []const T, indices: @Vector(N, u32), active: Mask, fill: T) V {
            return @import("ops/gather_x86.zig").gatherNarrow(T, N, src, indices, active.lanes, fill);
        }

        /// Ordered portable scatter: later active lanes overwrite repeated indices.
        pub inline fn scatter(dst: []T, indices: Indices, active: Mask, value: V) void {
            const selected: [N]bool = active.lanes;
            const offsets: [N]usize = indices;
            const values: [N]T = value;
            for (0..N) |i| if (selected[i]) {
                std.debug.assert(offsets[i] < dst.len);
                dst.ptr[offsets[i]] = values[i];
            };
        }

        pub inline fn widen(comptime U: type, value: V) rebind(U).V {
            requireElement(U);
            if (@bitSizeOf(U) <= @bitSizeOf(T)) @compileError("zev widen requires wider elements");
            return switch (@typeInfo(T)) {
                .int => if (@typeInfo(U) == .int) blk: {
                    if (@typeInfo(T).int.signedness != @typeInfo(U).int.signedness)
                        @compileError("zev widen preserves signedness");
                    break :blk @intCast(value);
                } else @compileError("zev widen preserves numeric category"),
                .float => if (@typeInfo(U) == .float) @floatCast(value) else @compileError("zev widen preserves numeric category"),
                else => unreachable,
            };
        }

        /// Saturating integer conversion, distinct from truncation and bit reinterpretation.
        pub inline fn narrowSat(comptime U: type, value: V) rebind(U).V {
            requireElement(U);
            if (@typeInfo(T) != .int or @typeInfo(U) != .int or @bitSizeOf(U) >= @bitSizeOf(T))
                @compileError("zev narrowSat requires a narrower integer element");
            const narrow_x86 = @import("ops/narrow_sat_x86.zig");
            if (!@inComptime() and comptime narrow_x86.supportsNarrowSat(T, U, N))
                return narrow_x86.narrowSat(T, U, N, value);
            const narrow_aarch64 = @import("ops/narrow_sat_aarch64.zig");
            if (!@inComptime() and comptime narrow_aarch64.supportsNarrowSat(T, U, N))
                return narrow_aarch64.narrowSat(T, U, N, value);
            var result: rebind(U).V = undefined;
            const Wide = i128;
            inline for (0..N) |i| {
                const scalar: Wide = value[i];
                result[i] = @intCast(@min(@max(scalar, @as(Wide, std.math.minInt(U))), @as(Wide, std.math.maxInt(U))));
            }
            return result;
        }

        pub inline fn narrowWrap(comptime U: type, value: V) rebind(U).V {
            requireElement(U);
            if (@typeInfo(T) != .int or @typeInfo(U) != .int or @bitSizeOf(U) >= @bitSizeOf(T))
                @compileError("zev narrowWrap requires a narrower integer element");
            const Unsigned = @Vector(N, @Int(.unsigned, @bitSizeOf(U)));
            const bits: @Vector(N, @Int(.unsigned, @bitSizeOf(T))) = @bitCast(value);
            return @bitCast(@as(Unsigned, @truncate(bits)));
        }

        pub inline fn bitReinterpret(comptime U: type, value: V) repartition(U).V {
            return @bitCast(value);
        }

        /// Compile-time permutation. Indices are lanes, independent of physical registers.
        pub inline fn shuffle(value: V, comptime indices: [N]usize) V {
            const permutation = comptime blk: {
                var result: [N]i32 = undefined;
                for (indices, 0..) |index, i| {
                    if (index >= N) @compileError("zev shuffle index is outside the vector");
                    result[i] = @intCast(index);
                }
                break :blk result;
            };
            return @shuffle(T, value, undefined, permutation);
        }
    };
}
