//! zev: zero-cost ergonomic vectors for Zig.
//!
//! This package is intentionally shaped like a modern Zig answer to C++ Highway:
//! instead of macro-selected targets and wrapper-heavy overload sets, `zev` uses
//! comptime descriptors, Zig vector types, and explicit masks.  The result is a
//! small API surface that remains portable while still compiling down to the
//! target's native SIMD instructions when they are available.
//!
//! Quick start:
//!
//! ```zig
//! const zev = @import("zev");
//!
//! const V = zev.Native(f32);        // target-preferred lane count, scalar fallback
//! const x = V.load(input[0..]);
//! const y = x.mulAdd(V.splat(2), V.splat(1));
//! y.store(output[0..]);
//! ```

const std = @import("std");
const builtin = @import("builtin");
const simd = std.simd;

pub const version = "0.1.0";

/// Brain floating-point 16-bit storage value.
///
/// Zig 0.16 does not expose a native `bf16` arithmetic lane type, so zev keeps
/// bfloat16 support explicit: `Bf16` is a compact storage/conversion type, and
/// `Bf16x(lanes)` is a vectorized storage wrapper that converts to/from f32
/// vectors for arithmetic.
pub const Bf16 = struct {
    bits: u16,

    pub inline fn fromBits(bits: u16) Bf16 {
        return .{ .bits = bits };
    }

    pub inline fn toBits(self: Bf16) u16 {
        return self.bits;
    }

    pub inline fn fromF32(value: f32) Bf16 {
        var bits: u32 = @bitCast(value);
        const lsb = (bits >> 16) & 1;
        bits +%= 0x7fff + lsb;
        return .{ .bits = @truncate(bits >> 16) };
    }

    pub inline fn toF32(self: Bf16) f32 {
        return @bitCast(@as(u32, self.bits) << 16);
    }
};

/// Returns whether `T` is supported as a SIMD lane by zev.
///
/// The initial design deliberately accepts integer and floating-point lanes.
/// Bool lanes are represented as masks, mirroring Highway's distinction between
/// data vectors and mask vectors.
pub inline fn isLaneType(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int, .float => @bitSizeOf(T) > 0,
        else => false,
    };
}

inline fn requireLaneType(comptime T: type) void {
    if (!isLaneType(T)) {
        @compileError("zev SIMD lanes must be integer or floating-point types, got " ++ @typeName(T));
    }
}

inline fn requireLanes(comptime lanes: usize) void {
    if (lanes == 0) @compileError("zev vectors must have at least one lane");
}

inline fn requireIntLane(comptime T: type, comptime op_name: []const u8) void {
    requireLaneType(T);
    if (@typeInfo(T) != .int) {
        @compileError(op_name ++ " requires an integer lane type, got " ++ @typeName(T));
    }
}

inline fn requireFloatLane(comptime T: type, comptime op_name: []const u8) void {
    requireLaneType(T);
    if (@typeInfo(T) != .float) {
        @compileError(op_name ++ " requires a floating-point lane type, got " ++ @typeName(T));
    }
}

inline fn requireSignedOrFloat(comptime T: type, comptime op_name: []const u8) void {
    requireLaneType(T);
    switch (@typeInfo(T)) {
        .float => {},
        .int => |info| if (info.signedness != .signed) {
            @compileError(op_name ++ " requires a signed integer or floating-point lane, got " ++ @typeName(T));
        },
        else => unreachable,
    }
}

inline fn requireAbsDiffIntOutput(comptime Source: type, comptime U: type, comptime op_name: []const u8) void {
    requireIntLane(Source, op_name);
    requireIntLane(U, op_name);
    const info = @typeInfo(U).int;
    if (info.signedness != .unsigned) {
        @compileError(op_name ++ " for integer lanes requires an unsigned integer output type, got " ++ @typeName(U));
    }
    if (@bitSizeOf(U) < @bitSizeOf(Source)) {
        @compileError(op_name ++ " output type " ++ @typeName(U) ++ " is too narrow for exact absolute differences of " ++ @typeName(Source));
    }
}

inline fn zeroScalar(comptime T: type) T {
    requireLaneType(T);
    return @as(T, 0);
}

inline fn oneScalar(comptime T: type) T {
    requireLaneType(T);
    return @as(T, 1);
}

inline fn scalarFromIndex(comptime T: type, comptime value: usize) T {
    return switch (@typeInfo(T)) {
        .int => @as(T, @intCast(value)),
        .float => @as(T, @floatFromInt(value)),
        else => unreachable,
    };
}

inline fn castScalar(comptime U: type, value: anytype) U {
    requireLaneType(U);
    const S = @TypeOf(value);
    requireLaneType(S);

    return switch (@typeInfo(S)) {
        .int => switch (@typeInfo(U)) {
            .int => @as(U, @intCast(value)),
            .float => @as(U, @floatFromInt(value)),
            else => unreachable,
        },
        .float => switch (@typeInfo(U)) {
            .int => @as(U, @intFromFloat(value)),
            .float => @as(U, @floatCast(value)),
            else => unreachable,
        },
        else => unreachable,
    };
}

inline fn absDiffScalarAs(comptime U: type, a: anytype, b: anytype) U {
    @setEvalBranchQuota(10_000);
    requireLaneType(U);
    const S = @TypeOf(a);
    if (@TypeOf(b) != S) {
        @compileError("absDiffScalarAs requires matching input types, got " ++ @typeName(S) ++ " and " ++ @typeName(@TypeOf(b)));
    }
    requireLaneType(S);

    return switch (@typeInfo(S)) {
        .float => blk: {
            comptime requireFloatLane(U, "absDiffScalarAs");
            break :blk @abs(castScalar(U, a) - castScalar(U, b));
        },
        .int => |info| blk: {
            comptime requireAbsDiffIntOutput(S, U, "absDiffScalarAs");
            if (info.signedness == .unsigned) {
                break :blk if (a >= b) @as(U, @intCast(a - b)) else @as(U, @intCast(b - a));
            }

            const WideSigned = @Int(.signed, @bitSizeOf(S) + 1);
            const diff = @as(WideSigned, a) - @as(WideSigned, b);
            const magnitude: @Int(.unsigned, @bitSizeOf(S)) = @intCast(if (diff < 0) -diff else diff);
            break :blk @intCast(magnitude);
        },
        else => unreachable,
    };
}

inline fn saturatingIntCastScalar(comptime U: type, value: anytype) U {
    requireIntLane(U, "narrowSat");
    const S = @TypeOf(value);
    requireIntLane(S, "narrowSat");

    const src_info = @typeInfo(S).int;
    const dst_info = @typeInfo(U).int;
    return switch (src_info.signedness) {
        .signed => switch (dst_info.signedness) {
            .signed => blk: {
                const lo: S = @intCast(std.math.minInt(U));
                const hi: S = @intCast(std.math.maxInt(U));
                break :blk @intCast(@min(@max(value, lo), hi));
            },
            .unsigned => blk: {
                if (value <= 0) break :blk 0;
                const hi: S = @intCast(std.math.maxInt(U));
                break :blk @intCast(@min(value, hi));
            },
        },
        .unsigned => switch (dst_info.signedness) {
            .signed => blk: {
                const hi: S = @intCast(std.math.maxInt(U));
                break :blk @intCast(@min(value, hi));
            },
            .unsigned => blk: {
                const hi: S = @intCast(std.math.maxInt(U));
                break :blk @intCast(@min(value, hi));
            },
        },
    };
}

inline fn wrappingIntCastScalar(comptime U: type, value: anytype) U {
    requireIntLane(U, "narrowWrap");
    const S = @TypeOf(value);
    requireIntLane(S, "narrowWrap");

    const SrcUnsigned = @Int(.unsigned, @bitSizeOf(S));
    const DstUnsigned = @Int(.unsigned, @bitSizeOf(U));
    const raw: SrcUnsigned = @bitCast(value);
    const narrowed: DstUnsigned = @truncate(raw);
    return switch (@typeInfo(U).int.signedness) {
        .unsigned => narrowed,
        .signed => @bitCast(narrowed),
    };
}

/// Target-preferred lane count for `T`, falling back to 1 when Zig recommends
/// scalar code for the selected CPU.
pub inline fn nativeLaneCount(comptime T: type) comptime_int {
    requireLaneType(T);
    return simd.suggestVectorLength(T) orelse 1;
}

/// Number of lanes of `T` that fit in `bits` bits. At least one lane is
/// required; use `Fixed(T, bits)` when you want a Highway-like fixed-width tag.
pub inline fn lanesForBits(comptime T: type, comptime bits: usize) comptime_int {
    requireLaneType(T);
    const lane_bits = @max(@bitSizeOf(T), 8);
    if (bits < lane_bits) {
        @compileError("requested vector width is smaller than one lane of " ++ @typeName(T));
    }
    return bits / lane_bits;
}

/// Target-preferred lane count capped to a maximum bit width.
///
/// This is useful when an algorithm wants Zig's native target choice, but wants
/// to avoid very wide vectors for code-size, register-pressure, or latency
/// reasons.
pub inline fn cappedLaneCount(comptime T: type, comptime max_bits: usize) comptime_int {
    const native_lanes = nativeLaneCount(T);
    const max_lanes = lanesForBits(T, max_bits);
    return if (native_lanes < max_lanes) native_lanes else max_lanes;
}

/// Fraction of the target-preferred lane count, rounded down with a minimum of
/// one lane.
///
/// `fractionLaneCount(T, 1, 2)` is the Zig-style equivalent of "half native".
/// Numerators greater than denominators are allowed for algorithms that want a
/// multiple of native lanes while still spelling the relationship explicitly.
pub inline fn fractionLaneCount(comptime T: type, comptime numerator: usize, comptime denominator: usize) comptime_int {
    requireLaneType(T);
    if (numerator == 0) @compileError("fractionLaneCount numerator must be non-zero");
    if (denominator == 0) @compileError("fractionLaneCount denominator must be non-zero");
    const scaled = nativeLaneCount(T) * numerator / denominator;
    return if (scaled == 0) 1 else scaled;
}

/// Highway-style descriptor: a comptime tag that names the lane type, lane
/// count, concrete vector type, and mask type.
pub inline fn Descriptor(comptime T: type, comptime lanes: usize) type {
    requireLaneType(T);
    requireLanes(lanes);

    return struct {
        pub const Lane = T;
        pub const lane_count = lanes;
        pub const bit_count = lanes * @bitSizeOf(T);
        pub const byte_count = (bit_count + 7) / 8;
        pub const V = Vec(T, lanes);
        pub const M = Mask(T, lanes);

        pub inline fn zero() V {
            return V.zero();
        }

        pub inline fn one() V {
            return V.one();
        }

        pub inline fn splat(value: T) V {
            return V.splat(value);
        }

        pub inline fn iota(start: T, step: T) V {
            return V.iota(start, step);
        }
    };
}

/// Convenience alias for `Descriptor`.
pub inline fn D(comptime T: type, comptime lanes: usize) type {
    return Descriptor(T, lanes);
}

/// Target-preferred descriptor for `T`.
pub inline fn NativeD(comptime T: type) type {
    return Descriptor(T, nativeLaneCount(T));
}

/// Fixed-bit-width descriptor for `T`.
pub inline fn FixedD(comptime T: type, comptime bits: usize) type {
    return Descriptor(T, lanesForBits(T, bits));
}

/// Target-preferred descriptor capped to a maximum bit width.
pub inline fn CappedD(comptime T: type, comptime max_bits: usize) type {
    return Descriptor(T, cappedLaneCount(T, max_bits));
}

/// Descriptor whose lane count is a fraction of the target-preferred width.
pub inline fn FractionD(comptime T: type, comptime numerator: usize, comptime denominator: usize) type {
    return Descriptor(T, fractionLaneCount(T, numerator, denominator));
}

/// Target-preferred vector for `T`.
pub inline fn Native(comptime T: type) type {
    return Vec(T, nativeLaneCount(T));
}

/// Fixed-bit-width vector for `T`, e.g. `Fixed(f32, 128)` is 4 lanes.
pub inline fn Fixed(comptime T: type, comptime bits: usize) type {
    return Vec(T, lanesForBits(T, bits));
}

/// Target-preferred vector capped to a maximum bit width.
pub inline fn Capped(comptime T: type, comptime max_bits: usize) type {
    return Vec(T, cappedLaneCount(T, max_bits));
}

/// Vector whose lane count is a fraction of the target-preferred width.
pub inline fn Fraction(comptime T: type, comptime numerator: usize, comptime denominator: usize) type {
    return Vec(T, fractionLaneCount(T, numerator, denominator));
}

/// Explicit cache prefetch hint. This does not dereference `ptr`; unsupported
/// targets simply ignore the hint, matching Zig's `@prefetch` semantics.
pub inline fn prefetch(ptr: anytype, comptime options: std.builtin.PrefetchOptions) void {
    @prefetch(ptr, options);
}

/// Vectorized bfloat16 storage. Arithmetic is intentionally explicit via f32.
pub inline fn Bf16x(comptime lanes: usize) type {
    requireLanes(lanes);

    return struct {
        const Self = @This();

        pub const lane_count = lanes;
        pub const Raw = @Vector(lanes, u16);
        pub const F32 = Vec(f32, lanes);

        raw: Raw,

        pub inline fn init(raw: Raw) Self {
            return .{ .raw = raw };
        }

        pub inline fn splat(value: Bf16) Self {
            return .{ .raw = @splat(value.bits) };
        }

        pub inline fn fromArray(values: [lanes]Bf16) Self {
            var bits: [lanes]u16 = undefined;
            inline for (0..lanes) |i| bits[i] = values[i].bits;
            return .{ .raw = bits };
        }

        pub inline fn toArray(self: Self) [lanes]Bf16 {
            const bits: [lanes]u16 = self.raw;
            var out: [lanes]Bf16 = undefined;
            inline for (0..lanes) |i| out[i] = .{ .bits = bits[i] };
            return out;
        }

        pub inline fn fromF32Array(values: [lanes]f32) Self {
            var out: [lanes]Bf16 = undefined;
            inline for (0..lanes) |i| out[i] = Bf16.fromF32(values[i]);
            return fromArray(out);
        }

        pub inline fn toF32Array(self: Self) [lanes]f32 {
            const values = self.toArray();
            var out: [lanes]f32 = undefined;
            inline for (0..lanes) |i| out[i] = values[i].toF32();
            return out;
        }

        pub inline fn fromF32Vec(values: F32) Self {
            return fromF32Array(values.toArray());
        }

        pub inline fn toF32Vec(self: Self) F32 {
            return F32.fromArray(self.toF32Array());
        }

        pub inline fn load(slice: []const Bf16) Self {
            std.debug.assert(slice.len >= lanes);
            var values: [lanes]Bf16 = undefined;
            @memcpy(values[0..], slice[0..lanes]);
            return fromArray(values);
        }

        pub inline fn store(self: Self, dest: []Bf16) void {
            std.debug.assert(dest.len >= lanes);
            const values = self.toArray();
            @memcpy(dest[0..lanes], values[0..]);
        }
    };
}

/// Runtime-dispatch feature snapshot consumed by `DispatchTable`.
///
/// This deliberately separates feature collection from dispatch selection:
/// embedders can fill it from OS/CPU probing when available, while the default
/// value remains portable and deterministic for tests and cross-compilation.
pub const DispatchFeatures = struct {
    native_lanes: usize,
    max_lanes: usize,
    prefer_wide: bool = false,
};

pub const TargetFeatures = struct {
    sse2: bool = false,
    sse4_1: bool = false,
    sse4_2: bool = false,
    avx: bool = false,
    avx2: bool = false,
    fma: bool = false,
    popcnt: bool = false,
    avx512f: bool = false,
    avx512bw: bool = false,
    avx512dq: bool = false,
    avx512vl: bool = false,
    avx512vpopcntdq: bool = false,
    neon: bool = false,
    sve: bool = false,
    sve2: bool = false,
    wasm_simd128: bool = false,
    riscv_v: bool = false,
    riscv_zvl256b: bool = false,

    pub inline fn anySimd(self: TargetFeatures) bool {
        return self.sse2 or self.sse4_1 or self.sse4_2 or self.avx or self.avx2 or self.avx512f or self.avx512bw or self.avx512dq or self.avx512vl or self.avx512vpopcntdq or
            self.neon or self.sve or self.sve2 or self.wasm_simd128 or self.riscv_v;
    }

    pub inline fn preferWide(self: TargetFeatures) bool {
        return self.avx2 or self.avx512f or self.avx512bw or self.avx512dq or self.avx512vl or self.avx512vpopcntdq or self.sve or self.sve2 or self.wasm_simd128 or self.riscv_v;
    }

    pub fn parse(text: []const u8) TargetFeatures {
        var out: TargetFeatures = .{};
        var it = std.mem.tokenizeAny(u8, text, ", +;\t\r\n");
        while (it.next()) |feature| {
            if (std.mem.eql(u8, feature, "sse2")) {
                out.sse2 = true;
            } else if (std.mem.eql(u8, feature, "sse4_1") or std.mem.eql(u8, feature, "sse4.1") or std.mem.eql(u8, feature, "sse41")) {
                out.sse4_1 = true;
            } else if (std.mem.eql(u8, feature, "sse4_2") or std.mem.eql(u8, feature, "sse4.2") or std.mem.eql(u8, feature, "sse42")) {
                out.sse4_2 = true;
            } else if (std.mem.eql(u8, feature, "avx")) {
                out.avx = true;
            } else if (std.mem.eql(u8, feature, "avx2")) {
                out.avx2 = true;
            } else if (std.mem.eql(u8, feature, "fma")) {
                out.fma = true;
            } else if (std.mem.eql(u8, feature, "popcnt")) {
                out.popcnt = true;
            } else if (std.mem.eql(u8, feature, "avx512f")) {
                out.avx512f = true;
            } else if (std.mem.eql(u8, feature, "avx512bw")) {
                out.avx512bw = true;
            } else if (std.mem.eql(u8, feature, "avx512dq")) {
                out.avx512dq = true;
            } else if (std.mem.eql(u8, feature, "avx512vl")) {
                out.avx512vl = true;
            } else if (std.mem.eql(u8, feature, "avx512vpopcntdq")) {
                out.avx512vpopcntdq = true;
            } else if (std.mem.eql(u8, feature, "neon")) {
                out.neon = true;
            } else if (std.mem.eql(u8, feature, "sve")) {
                out.sve = true;
            } else if (std.mem.eql(u8, feature, "sve2")) {
                out.sve2 = true;
            } else if (std.mem.eql(u8, feature, "wasm_simd128")) {
                out.wasm_simd128 = true;
            } else if (std.mem.eql(u8, feature, "simd128")) {
                out.wasm_simd128 = true;
            } else if (std.mem.eql(u8, feature, "riscv_v")) {
                out.riscv_v = true;
            } else if (std.mem.eql(u8, feature, "rvv")) {
                out.riscv_v = true;
            } else if (std.mem.eql(u8, feature, "zvl256b")) {
                out.riscv_zvl256b = true;
            }
        }
        return out;
    }
};

pub const PlatformClass = enum {
    scalar,
    x86_sse,
    x86_avx,
    x86_avx512,
    arm_neon,
    arm_sve,
    wasm_simd128,
    riscv_v,
};

pub const PlatformStrategy = struct {
    class: PlatformClass,
    recommended_vector_bits: usize,
    prefer_fma: bool = false,
    prefer_popcount: bool = false,
    prefer_gather_scatter: bool = false,
    prefer_predication: bool = false,
};

/// Maps the stable feature vocabulary into an explicit platform strategy.
///
/// This is intentionally policy-only: algorithms can inspect this value and
/// choose Zig-style `Native`/`Fixed` widths or specialized code paths without
/// exposing Highway-compatible descriptor tags.
pub fn platformStrategyFromFeatures(features: TargetFeatures) PlatformStrategy {
    if (features.avx512f or features.avx512bw or features.avx512dq or features.avx512vl) return .{
        .class = .x86_avx512,
        .recommended_vector_bits = 512,
        .prefer_fma = features.fma,
        .prefer_popcount = features.popcnt or features.avx512vpopcntdq,
        .prefer_gather_scatter = true,
        .prefer_predication = true,
    };
    if (features.avx2 or features.avx) return .{
        .class = .x86_avx,
        .recommended_vector_bits = 256,
        .prefer_fma = features.fma,
        .prefer_popcount = features.popcnt,
        .prefer_gather_scatter = features.avx2,
    };
    if (features.sse2 or features.sse4_1 or features.sse4_2) return .{
        .class = .x86_sse,
        .recommended_vector_bits = 128,
        .prefer_popcount = features.popcnt,
    };
    if (features.sve or features.sve2) return .{
        .class = .arm_sve,
        .recommended_vector_bits = if (features.sve2) 512 else 256,
        .prefer_gather_scatter = true,
        .prefer_predication = true,
    };
    if (features.neon) return .{
        .class = .arm_neon,
        .recommended_vector_bits = 128,
    };
    if (features.wasm_simd128) return .{
        .class = .wasm_simd128,
        .recommended_vector_bits = 128,
    };
    if (features.riscv_v) return .{
        .class = .riscv_v,
        .recommended_vector_bits = if (features.riscv_zvl256b) 256 else 128,
        .prefer_gather_scatter = true,
        .prefer_predication = true,
    };
    return .{
        .class = .scalar,
        .recommended_vector_bits = 0,
    };
}

pub inline fn currentPlatformStrategy() PlatformStrategy {
    return platformStrategyFromFeatures(currentTargetFeatures());
}

/// Maps a Zig CPU feature set into zev's stable SIMD feature vocabulary.
pub fn targetFeaturesFromCpu(cpu: std.Target.Cpu) TargetFeatures {
    return switch (cpu.arch) {
        .x86, .x86_64 => .{
            .sse2 = cpu.has(.x86, .sse2),
            .sse4_1 = cpu.has(.x86, .sse4_1),
            .sse4_2 = cpu.has(.x86, .sse4_2),
            .avx = cpu.has(.x86, .avx),
            .avx2 = cpu.has(.x86, .avx2),
            .fma = cpu.has(.x86, .fma),
            .popcnt = cpu.has(.x86, .popcnt),
            .avx512f = cpu.has(.x86, .avx512f),
            .avx512bw = cpu.has(.x86, .avx512bw),
            .avx512dq = cpu.has(.x86, .avx512dq),
            .avx512vl = cpu.has(.x86, .avx512vl),
            .avx512vpopcntdq = cpu.has(.x86, .avx512vpopcntdq),
        },
        .arm, .armeb, .thumb, .thumbeb => .{
            .neon = cpu.has(.arm, .neon),
        },
        .aarch64, .aarch64_be => .{
            .neon = cpu.has(.aarch64, .neon),
            .sve = cpu.has(.aarch64, .sve),
            .sve2 = cpu.has(.aarch64, .sve2),
        },
        .wasm32, .wasm64 => .{
            .wasm_simd128 = cpu.has(.wasm, .simd128),
        },
        .riscv32, .riscv32be, .riscv64, .riscv64be => .{
            .riscv_v = cpu.has(.riscv, .v),
            .riscv_zvl256b = cpu.has(.riscv, .zvl256b),
        },
        else => .{},
    };
}

/// Maps a Zig target into zev's stable SIMD feature vocabulary.
pub inline fn targetFeaturesFromTarget(target: std.Target) TargetFeatures {
    return targetFeaturesFromCpu(target.cpu);
}

/// SIMD feature snapshot for the current compilation target.
pub inline fn currentTargetFeatures() TargetFeatures {
    return targetFeaturesFromCpu(builtin.cpu);
}

/// Optional runtime feature override hook.
///
/// This reads a delimited feature list such as `"sse2,avx2"` or `"simd128"`
/// from an environment variable and parses it into `TargetFeatures`.  It is not
/// a full CPU probe; it is a deterministic integration point for applications
/// or test harnesses that already know the runtime CPU features.
pub fn targetFeaturesFromEnv(name: [*:0]const u8) ?TargetFeatures {
    if (!builtin.link_libc) return null;
    const value = std.c.getenv(name) orelse return null;
    return TargetFeatures.parse(std.mem.span(value));
}

/// Attempts to probe the host CPU/OS at runtime.
///
/// This uses Zig's native target resolver so x86 gets CPUID/OSXSAVE-aware
/// feature detection, and supported OS/architecture combinations such as
/// Linux/macOS/Windows ARM get their native OS register or aux-vector based
/// detection. Returns `null` only if the resolver itself fails; unsupported
/// architectures fall back to Zig's baseline CPU for that target.
pub fn detectRuntimeTargetFeatures(io: std.Io) ?TargetFeatures {
    const target = std.zig.system.resolveTargetQuery(io, .{
        .cpu_model = .native,
    }) catch return null;
    return targetFeaturesFromTarget(target);
}

/// Runtime feature snapshot with a compile-target fallback.
pub fn runtimeTargetFeatures(io: std.Io) TargetFeatures {
    return detectRuntimeTargetFeatures(io) orelse currentTargetFeatures();
}

/// Converts runtime CPU probing into dispatch-table lane preferences.
pub fn dispatchFeaturesFromRuntime(comptime T: type, io: std.Io, comptime wide_bits: usize) DispatchFeatures {
    return dispatchFeaturesFromTarget(T, runtimeTargetFeatures(io), wide_bits);
}

pub inline fn defaultDispatchFeatures(comptime T: type) DispatchFeatures {
    const lanes = nativeLaneCount(T);
    return .{
        .native_lanes = lanes,
        .max_lanes = lanes,
        .prefer_wide = false,
    };
}

pub inline fn dispatchFeaturesFromTarget(comptime T: type, target_features: TargetFeatures, comptime wide_bits: usize) DispatchFeatures {
    const native_lanes = nativeLaneCount(T);
    const wide_lanes = lanesForBits(T, wide_bits);
    const prefer_wide = target_features.preferWide();
    return .{
        .native_lanes = native_lanes,
        .max_lanes = if (prefer_wide) @max(native_lanes, wide_lanes) else native_lanes,
        .prefer_wide = prefer_wide,
    };
}

pub const DispatchPreference = enum {
    scalar,
    native,
    wide,
    auto,
};

/// Runtime-selectable table of function implementations.
///
/// `Fn` is expected to be a function-pointer type, e.g.
/// `*const fn ([]const f32, []f32) void`.  `native` should use `Native(T)`;
/// `wide` can use a wider fixed descriptor when that is beneficial and safe.
pub inline fn DispatchTable(comptime Fn: type) type {
    switch (@typeInfo(Fn)) {
        .pointer => |ptr| if (@typeInfo(ptr.child) != .@"fn") {
            @compileError("DispatchTable expects a function pointer type, got " ++ @typeName(Fn));
        },
        else => @compileError("DispatchTable expects a function pointer type, got " ++ @typeName(Fn)),
    }

    return struct {
        const Self = @This();

        scalar: Fn,
        native: ?Fn = null,
        wide: ?Fn = null,

        pub inline fn select(self: Self, preference: DispatchPreference, features: DispatchFeatures) Fn {
            return switch (preference) {
                .scalar => self.scalar,
                .native => self.native orelse self.scalar,
                .wide => self.wide orelse (self.native orelse self.scalar),
                .auto => if (features.prefer_wide and features.max_lanes > features.native_lanes)
                    self.wide orelse (self.native orelse self.scalar)
                else
                    self.native orelse self.scalar,
            };
        }
    };
}

/// Named runtime-dispatch registry. This is a small layer over
/// `DispatchTable` that preserves which implementation was selected, useful for
/// diagnostics, tests, and future multi-version dispatch logs.
pub inline fn DispatchRegistry(comptime Fn: type) type {
    _ = DispatchTable(Fn);

    return struct {
        const Self = @This();

        pub const Entry = struct {
            name: []const u8,
            function: Fn,
        };

        scalar: Entry,
        native: ?Entry = null,
        wide: ?Entry = null,

        pub inline fn table(self: Self) DispatchTable(Fn) {
            return .{
                .scalar = self.scalar.function,
                .native = if (self.native) |entry| entry.function else null,
                .wide = if (self.wide) |entry| entry.function else null,
            };
        }

        pub inline fn selectEntry(self: Self, preference: DispatchPreference, features: DispatchFeatures) Entry {
            return switch (preference) {
                .scalar => self.scalar,
                .native => self.native orelse self.scalar,
                .wide => self.wide orelse (self.native orelse self.scalar),
                .auto => if (features.prefer_wide and features.max_lanes > features.native_lanes)
                    self.wide orelse (self.native orelse self.scalar)
                else
                    self.native orelse self.scalar,
            };
        }

        pub inline fn select(self: Self, preference: DispatchPreference, features: DispatchFeatures) Fn {
            return self.selectEntry(preference, features).function;
        }
    };
}

/// Executable dispatch wrapper: stores a registry, features, and preference,
/// then calls the selected implementation.  This is still explicit Zig-style
/// dispatch; applications choose when and where to construct it.
pub inline fn DispatchedAlgorithm(comptime Fn: type) type {
    const Registry = DispatchRegistry(Fn);
    const FnInfo = @typeInfo(@typeInfo(Fn).pointer.child).@"fn";
    const Return = FnInfo.return_type orelse void;

    return struct {
        const Self = @This();

        registry: Registry,
        preference: DispatchPreference = .auto,
        features: DispatchFeatures,

        pub inline fn selected(self: Self) Registry.Entry {
            return self.registry.selectEntry(self.preference, self.features);
        }

        pub inline fn call(self: Self, args: anytype) Return {
            return @call(.auto, self.selected().function, args);
        }
    };
}

inline fn interleaveMask(comptime lanes: usize, comptime offset: usize) [lanes]i32 {
    var indexes: [lanes]i32 = undefined;
    for (&indexes, 0..) |*index, i| {
        const source_lane: i32 = @intCast(offset + i / 2);
        index.* = if (i % 2 == 0) source_lane else ~source_lane;
    }
    return indexes;
}

/// Mask associated with a data vector of `T` and `lanes` lanes.
///
/// Masks are typed by their data lane type so that APIs can retain descriptor
/// information, even though the raw representation is `@Vector(lanes, bool)`.
pub inline fn Mask(comptime T: type, comptime lanes: usize) type {
    requireLaneType(T);
    requireLanes(lanes);

    return struct {
        const Self = @This();

        pub const Lane = T;
        pub const lane_count = lanes;
        pub const Raw = @Vector(lanes, bool);
        pub const Index = std.math.IntFittingRange(0, lanes - 1);
        pub const Count = std.math.IntFittingRange(0, lanes);
        pub const Bits = @Int(.unsigned, lanes);
        pub const IndexList = struct {
            indexes: [lanes]Index,
            count: Count,
        };

        raw: Raw,

        pub inline fn init(raw: Raw) Self {
            return .{ .raw = raw };
        }

        pub inline fn splat(value: bool) Self {
            return .{ .raw = @splat(value) };
        }

        pub inline fn allTrue() Self {
            return splat(true);
        }

        pub inline fn allFalse() Self {
            return splat(false);
        }

        pub inline fn fromArray(values: [lanes]bool) Self {
            return .{ .raw = values };
        }

        pub inline fn toArray(self: Self) [lanes]bool {
            return self.raw;
        }

        pub inline fn not(self: Self) Self {
            return .{ .raw = self.raw == @as(Raw, @splat(false)) };
        }

        pub inline fn bitAnd(self: Self, rhs: Self) Self {
            return .{ .raw = self.raw & rhs.raw };
        }

        pub inline fn bitOr(self: Self, rhs: Self) Self {
            return .{ .raw = self.raw | rhs.raw };
        }

        pub inline fn bitXor(self: Self, rhs: Self) Self {
            return .{ .raw = self.raw != rhs.raw };
        }

        pub inline fn any(self: Self) bool {
            return @reduce(.Or, self.raw);
        }

        pub inline fn all(self: Self) bool {
            return @reduce(.And, self.raw);
        }

        pub inline fn none(self: Self) bool {
            return !self.any();
        }

        pub inline fn count(self: Self) Count {
            const ones: @Vector(lanes, Count) = @splat(1);
            const zeros: @Vector(lanes, Count) = @splat(0);
            return @reduce(.Add, @select(Count, self.raw, ones, zeros));
        }

        pub inline fn firstTrue(self: Self) ?Index {
            return simd.firstTrue(self.raw);
        }

        pub inline fn lastTrue(self: Self) ?Index {
            return simd.lastTrue(self.raw);
        }

        pub inline fn firstFalse(self: Self) ?Index {
            return self.not().firstTrue();
        }

        pub inline fn lastFalse(self: Self) ?Index {
            return self.not().lastTrue();
        }

        pub inline fn countFalse(self: Self) Count {
            return self.not().count();
        }

        pub inline fn leadingTrue(self: Self) Count {
            const values = self.toArray();
            var n: Count = 0;
            inline for (0..lanes) |i| {
                if (!values[i]) return n;
                n += 1;
            }
            return n;
        }

        pub inline fn trailingTrue(self: Self) Count {
            const values = self.toArray();
            var n: Count = 0;
            inline for (0..lanes) |offset| {
                const i = lanes - 1 - offset;
                if (!values[i]) return n;
                n += 1;
            }
            return n;
        }

        pub inline fn leadingFalse(self: Self) Count {
            return self.not().leadingTrue();
        }

        pub inline fn trailingFalse(self: Self) Count {
            return self.not().trailingTrue();
        }

        /// Convert mask lanes to a compact little-endian bitset: lane 0 is bit 0.
        pub inline fn toBits(self: Self) Bits {
            const values = self.toArray();
            var out: Bits = 0;
            inline for (0..lanes) |i| {
                if (values[i]) out |= @as(Bits, 1) << i;
            }
            return out;
        }

        /// Inverse of `toBits`.
        pub inline fn fromBits(bits: Bits) Self {
            var values: [lanes]bool = undefined;
            inline for (0..lanes) |i| {
                values[i] = ((bits >> i) & 1) != 0;
            }
            return fromArray(values);
        }

        pub inline fn toIndexes(self: Self) IndexList {
            const values = self.toArray();
            var indexes: [lanes]Index = @splat(0);
            var n: Count = 0;
            inline for (0..lanes) |i| {
                if (values[i]) {
                    indexes[n] = i;
                    n += 1;
                }
            }
            return .{ .indexes = indexes, .count = n };
        }

        pub inline fn storeIndexes(self: Self, dest: []Index) Count {
            const list = self.toIndexes();
            std.debug.assert(dest.len >= list.count);
            @memcpy(dest[0..list.count], list.indexes[0..list.count]);
            return list.count;
        }

        pub inline fn select(self: Self, comptime U: type, if_true: Vec(U, lanes), if_false: Vec(U, lanes)) Vec(U, lanes) {
            requireLaneType(U);
            return Vec(U, lanes).init(@select(U, self.raw, if_true.raw, if_false.raw));
        }
    };
}

/// Concrete data vector with `lanes` lanes of `T`.
///
/// `Vec` is a thin wrapper around Zig's `@Vector`; all methods are inline and
/// keep data in vector form unless a scalar fallback is explicitly required
/// (for example gather/scatter and compression).
pub inline fn Vec(comptime T: type, comptime lanes: usize) type {
    requireLaneType(T);
    requireLanes(lanes);

    return struct {
        const Self = @This();

        pub const Lane = T;
        pub const lane_count = lanes;
        pub const bit_count = lanes * @bitSizeOf(T);
        pub const byte_count = (bit_count + 7) / 8;
        pub const Raw = @Vector(lanes, T);
        pub const MaskType = Mask(T, lanes);
        pub const Index = std.math.IntFittingRange(0, lanes - 1);
        pub const Count = std.math.IntFittingRange(0, lanes);
        pub const IndexVector = @Vector(lanes, usize);

        raw: Raw,

        pub inline fn init(raw: Raw) Self {
            return .{ .raw = raw };
        }

        pub inline fn splat(value: T) Self {
            return .{ .raw = @splat(value) };
        }

        pub inline fn zero() Self {
            return splat(zeroScalar(T));
        }

        pub inline fn one() Self {
            return splat(oneScalar(T));
        }

        pub inline fn iota(start: T, step: T) Self {
            var values: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                values[i] = start + step * scalarFromIndex(T, i);
            }
            return fromArray(values);
        }

        pub inline fn fromArray(values: [lanes]T) Self {
            return .{ .raw = values };
        }

        pub inline fn toArray(self: Self) [lanes]T {
            return self.raw;
        }

        /// Compile-time lane extraction; use `extractRuntime` when the index is
        /// not comptime-known.
        pub inline fn lane(self: Self, comptime index: Index) T {
            return self.raw[index];
        }

        pub inline fn extractRuntime(self: Self, index: usize) T {
            std.debug.assert(index < lanes);
            const values = self.toArray();
            return values[index];
        }

        pub inline fn replaceLane(self: Self, comptime index: Index, value: T) Self {
            var values = self.toArray();
            values[index] = value;
            return fromArray(values);
        }

        pub inline fn map(self: Self, comptime f: fn (T) T) Self {
            const values = self.toArray();
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| out[i] = f(values[i]);
            return fromArray(out);
        }

        pub inline fn mapTo(self: Self, comptime U: type, comptime f: fn (T) U) Vec(U, lanes) {
            requireLaneType(U);
            const values = self.toArray();
            var out: [lanes]U = undefined;
            inline for (0..lanes) |i| out[i] = f(values[i]);
            return Vec(U, lanes).fromArray(out);
        }

        pub inline fn mapWhere(self: Self, mask: MaskType, comptime f: fn (T) T, otherwise: Self) Self {
            return blend(mask, self.map(f), otherwise);
        }

        pub inline fn maskFrom(self: Self, comptime predicate: fn (T) bool) MaskType {
            const values = self.toArray();
            var out: [lanes]bool = undefined;
            inline for (0..lanes) |i| out[i] = predicate(values[i]);
            return MaskType.fromArray(out);
        }

        pub inline fn countWhere(self: Self, comptime predicate: fn (T) bool) MaskType.Count {
            return self.maskFrom(predicate).count();
        }

        pub inline fn anyWhere(self: Self, comptime predicate: fn (T) bool) bool {
            return self.maskFrom(predicate).any();
        }

        pub inline fn allWhere(self: Self, comptime predicate: fn (T) bool) bool {
            return self.maskFrom(predicate).all();
        }

        pub inline fn mapReduce(self: Self, comptime U: type, comptime f: fn (T) U, comptime op: std.builtin.ReduceOp) U {
            return @reduce(op, self.mapTo(U, f).raw);
        }

        pub inline fn mapWhereReduce(
            self: Self,
            mask: MaskType,
            comptime U: type,
            comptime f: fn (T) U,
            otherwise: U,
            comptime op: std.builtin.ReduceOp,
        ) U {
            const mapped = self.mapTo(U, f);
            const selected = mask.select(U, mapped, Vec(U, lanes).splat(otherwise));
            return @reduce(op, selected.raw);
        }

        pub inline fn zipWith(self: Self, rhs: Self, comptime f: fn (T, T) T) Self {
            const a = self.toArray();
            const b = rhs.toArray();
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| out[i] = f(a[i], b[i]);
            return fromArray(out);
        }

        pub inline fn zipWithTo(self: Self, comptime U: type, rhs: Self, comptime f: fn (T, T) U) Vec(U, lanes) {
            requireLaneType(U);
            const a = self.toArray();
            const b = rhs.toArray();
            var out: [lanes]U = undefined;
            inline for (0..lanes) |i| out[i] = f(a[i], b[i]);
            return Vec(U, lanes).fromArray(out);
        }

        pub inline fn zipMask(self: Self, rhs: Self, comptime predicate: fn (T, T) bool) MaskType {
            const a = self.toArray();
            const b = rhs.toArray();
            var out: [lanes]bool = undefined;
            inline for (0..lanes) |i| out[i] = predicate(a[i], b[i]);
            return MaskType.fromArray(out);
        }

        pub inline fn fold(self: Self, comptime Acc: type, initial: Acc, comptime f: fn (Acc, T) Acc) Acc {
            const values = self.toArray();
            var acc = initial;
            inline for (0..lanes) |i| acc = f(acc, values[i]);
            return acc;
        }

        pub inline fn foldWhere(self: Self, mask: MaskType, comptime Acc: type, initial: Acc, comptime f: fn (Acc, T) Acc) Acc {
            const values = self.toArray();
            const flags = mask.toArray();
            var acc = initial;
            inline for (0..lanes) |i| {
                if (flags[i]) acc = f(acc, values[i]);
            }
            return acc;
        }

        pub inline fn mapSlice(input: []const T, output: []T, comptime f: fn (T) T) void {
            std.debug.assert(output.len >= input.len);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).map(f).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = f(input[i]);
            }
        }

        pub inline fn mapSliceChecked(input: []const T, output: []T, comptime f: fn (T) T) ?usize {
            if (output.len < input.len) return null;
            mapSlice(input, output, f);
            return input.len;
        }

        pub inline fn mapSliceTo(comptime U: type, input: []const T, output: []U, comptime f: fn (T) U) void {
            requireLaneType(U);
            std.debug.assert(output.len >= input.len);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).mapTo(U, f).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = f(input[i]);
            }
        }

        pub inline fn mapSliceToChecked(comptime U: type, input: []const T, output: []U, comptime f: fn (T) U) ?usize {
            if (output.len < input.len) return null;
            mapSliceTo(U, input, output, f);
            return input.len;
        }

        pub inline fn mapSliceWhere(
            input: []const T,
            output: []T,
            comptime predicate: fn (T) bool,
            comptime f: fn (T) T,
            otherwise: T,
        ) void {
            std.debug.assert(output.len >= input.len);
            const otherwise_v = splat(otherwise);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                v.mapWhere(v.maskFrom(predicate), f, otherwise_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = if (predicate(input[i])) f(input[i]) else otherwise;
            }
        }

        pub inline fn mapSliceWhereChecked(
            input: []const T,
            output: []T,
            comptime predicate: fn (T) bool,
            comptime f: fn (T) T,
            otherwise: T,
        ) ?usize {
            if (output.len < input.len) return null;
            mapSliceWhere(input, output, predicate, f, otherwise);
            return input.len;
        }

        pub inline fn zipSlice(lhs: []const T, rhs: []const T, output: []T, comptime f: fn (T, T) T) void {
            std.debug.assert(rhs.len >= lhs.len);
            std.debug.assert(output.len >= lhs.len);
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                load(lhs[i..]).zipWith(load(rhs[i..]), f).store(output[i..]);
            }
            while (i < lhs.len) : (i += 1) {
                output[i] = f(lhs[i], rhs[i]);
            }
        }

        pub inline fn zipSliceChecked(lhs: []const T, rhs: []const T, output: []T, comptime f: fn (T, T) T) ?usize {
            if (rhs.len < lhs.len or output.len < lhs.len) return null;
            zipSlice(lhs, rhs, output, f);
            return lhs.len;
        }

        pub inline fn zipSliceTo(comptime U: type, lhs: []const T, rhs: []const T, output: []U, comptime f: fn (T, T) U) void {
            requireLaneType(U);
            std.debug.assert(rhs.len >= lhs.len);
            std.debug.assert(output.len >= lhs.len);
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                load(lhs[i..]).zipWithTo(U, load(rhs[i..]), f).store(output[i..]);
            }
            while (i < lhs.len) : (i += 1) {
                output[i] = f(lhs[i], rhs[i]);
            }
        }

        pub inline fn zipSliceToChecked(comptime U: type, lhs: []const T, rhs: []const T, output: []U, comptime f: fn (T, T) U) ?usize {
            if (rhs.len < lhs.len or output.len < lhs.len) return null;
            zipSliceTo(U, lhs, rhs, output, f);
            return lhs.len;
        }

        pub inline fn foldSlice(input: []const T, comptime Acc: type, initial: Acc, comptime f: fn (Acc, T) Acc) Acc {
            var acc = initial;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                acc = load(input[i..]).fold(Acc, acc, f);
            }
            while (i < input.len) : (i += 1) {
                acc = f(acc, input[i]);
            }
            return acc;
        }

        pub inline fn foldSliceWhere(
            input: []const T,
            comptime predicate: fn (T) bool,
            comptime Acc: type,
            initial: Acc,
            comptime f: fn (Acc, T) Acc,
        ) Acc {
            var acc = initial;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                acc = v.foldWhere(v.maskFrom(predicate), Acc, acc, f);
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) acc = f(acc, input[i]);
            }
            return acc;
        }

        pub inline fn scanSlice(
            input: []const T,
            output: []T,
            comptime op: std.builtin.ReduceOp,
            initial: T,
        ) T {
            @setEvalBranchQuota(10_000);
            std.debug.assert(output.len >= input.len);
            var carry = initial;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const prefix = switch (op) {
                    .Add => load(input[i..]).prefixAdd(),
                    .Min => load(input[i..]).prefixMin(),
                    .Max => load(input[i..]).prefixMax(),
                    .And => load(input[i..]).prefixAnd(),
                    .Or => load(input[i..]).prefixOr(),
                    .Xor => load(input[i..]).prefixXor(),
                    else => @compileError("scanSlice supports Add/Min/Max/And/Or/Xor"),
                };
                const with_carry = switch (op) {
                    .Add => prefix.addScalar(carry),
                    .Min => prefix.min(splat(carry)),
                    .Max => prefix.max(splat(carry)),
                    .And => prefix.bitAnd(splat(carry)),
                    .Or => prefix.bitOr(splat(carry)),
                    .Xor => prefix.bitXor(splat(carry)),
                    else => unreachable,
                };
                with_carry.store(output[i..]);
                carry = with_carry.lane(lanes - 1);
            }
            while (i < input.len) : (i += 1) {
                carry = switch (op) {
                    .Add => carry + input[i],
                    .Min => @min(carry, input[i]),
                    .Max => @max(carry, input[i]),
                    .And => blk: {
                        comptime requireIntLane(T, "scanSlice And");
                        break :blk carry & input[i];
                    },
                    .Or => blk: {
                        comptime requireIntLane(T, "scanSlice Or");
                        break :blk carry | input[i];
                    },
                    .Xor => blk: {
                        comptime requireIntLane(T, "scanSlice Xor");
                        break :blk carry ^ input[i];
                    },
                    else => @compileError("scanSlice supports Add/Min/Max/And/Or/Xor"),
                };
                output[i] = carry;
            }
            return carry;
        }

        pub inline fn scanSliceChecked(
            input: []const T,
            output: []T,
            comptime op: std.builtin.ReduceOp,
            initial: T,
        ) ?T {
            if (output.len < input.len) return null;
            return scanSlice(input, output, op, initial);
        }

        pub inline fn scanSliceAdd(input: []const T, output: []T, initial: T) T {
            return scanSlice(input, output, .Add, initial);
        }

        pub inline fn scanSliceAddChecked(input: []const T, output: []T, initial: T) ?T {
            return scanSliceChecked(input, output, .Add, initial);
        }

        pub inline fn scanSliceMin(input: []const T, output: []T, initial: T) T {
            return scanSlice(input, output, .Min, initial);
        }

        pub inline fn scanSliceMinChecked(input: []const T, output: []T, initial: T) ?T {
            return scanSliceChecked(input, output, .Min, initial);
        }

        pub inline fn scanSliceMax(input: []const T, output: []T, initial: T) T {
            return scanSlice(input, output, .Max, initial);
        }

        pub inline fn scanSliceMaxChecked(input: []const T, output: []T, initial: T) ?T {
            return scanSliceChecked(input, output, .Max, initial);
        }

        pub inline fn scanSliceAnd(input: []const T, output: []T, initial: T) T {
            comptime requireIntLane(T, "scanSliceAnd");
            return scanSlice(input, output, .And, initial);
        }

        pub inline fn scanSliceAndChecked(input: []const T, output: []T, initial: T) ?T {
            comptime requireIntLane(T, "scanSliceAndChecked");
            return scanSliceChecked(input, output, .And, initial);
        }

        pub inline fn scanSliceOr(input: []const T, output: []T, initial: T) T {
            comptime requireIntLane(T, "scanSliceOr");
            return scanSlice(input, output, .Or, initial);
        }

        pub inline fn scanSliceOrChecked(input: []const T, output: []T, initial: T) ?T {
            comptime requireIntLane(T, "scanSliceOrChecked");
            return scanSliceChecked(input, output, .Or, initial);
        }

        pub inline fn scanSliceXor(input: []const T, output: []T, initial: T) T {
            comptime requireIntLane(T, "scanSliceXor");
            return scanSlice(input, output, .Xor, initial);
        }

        pub inline fn scanSliceXorChecked(input: []const T, output: []T, initial: T) ?T {
            comptime requireIntLane(T, "scanSliceXorChecked");
            return scanSliceChecked(input, output, .Xor, initial);
        }

        pub inline fn reduceAddCompensatedAs(self: Self, comptime U: type) U {
            comptime requireFloatLane(T, "reduceAddCompensatedAs");
            comptime requireFloatLane(U, "reduceAddCompensatedAs");
            const values = self.toArray();
            var sum: U = 0;
            var correction: U = 0;
            inline for (0..lanes) |i| {
                const value: U = @floatCast(values[i]);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        pub inline fn sumSliceAs(input: []const T, comptime U: type) U {
            requireLaneType(U);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).reduceAddAs(U);
            }
            while (i < input.len) : (i += 1) {
                total += castScalar(U, input[i]);
            }
            return total;
        }

        pub inline fn sumSliceWhereAs(input: []const T, comptime predicate: fn (T) bool, comptime U: type) U {
            requireLaneType(U);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                total += v.reduceAddWhereAs(v.maskFrom(predicate), U);
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) total += castScalar(U, input[i]);
            }
            return total;
        }

        inline fn sumSliceRangeAs(input: []const T, lo: T, hi: T, comptime U: type, comptime closed: bool) U {
            requireLaneType(U);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                total += v.reduceAddWhereAs(rangeMask(v, lo, hi, closed), U);
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) total += castScalar(U, input[i]);
            }
            return total;
        }

        pub inline fn sumSliceInRangeAs(input: []const T, lo: T, hi: T, comptime U: type) U {
            return sumSliceRangeAs(input, lo, hi, U, false);
        }

        pub inline fn sumSliceInClosedRangeAs(input: []const T, lo: T, hi: T, comptime U: type) U {
            return sumSliceRangeAs(input, lo, hi, U, true);
        }

        pub inline fn minSliceWhere(input: []const T, comptime predicate: fn (T) bool) ?T {
            var best: ?T = null;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = v.maskFrom(predicate);
                if (mask.any()) {
                    const chunk_min = v.reduceMinWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    best = if (best) |current| @min(current, chunk_min) else chunk_min;
                }
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    best = if (best) |current| @min(current, input[i]) else input[i];
                }
            }
            return best;
        }

        inline fn minSliceRange(input: []const T, lo: T, hi: T, comptime closed: bool) ?T {
            var best: ?T = null;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = rangeMask(v, lo, hi, closed);
                if (mask.any()) {
                    const chunk_min = v.reduceMinWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    best = if (best) |current| @min(current, chunk_min) else chunk_min;
                }
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) {
                    best = if (best) |current| @min(current, input[i]) else input[i];
                }
            }
            return best;
        }

        pub inline fn minSliceInRange(input: []const T, lo: T, hi: T) ?T {
            return minSliceRange(input, lo, hi, false);
        }

        pub inline fn minSliceInClosedRange(input: []const T, lo: T, hi: T) ?T {
            return minSliceRange(input, lo, hi, true);
        }

        pub inline fn maxSliceWhere(input: []const T, comptime predicate: fn (T) bool) ?T {
            var best: ?T = null;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = v.maskFrom(predicate);
                if (mask.any()) {
                    const chunk_max = v.reduceMaxWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    best = if (best) |current| @max(current, chunk_max) else chunk_max;
                }
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    best = if (best) |current| @max(current, input[i]) else input[i];
                }
            }
            return best;
        }

        inline fn maxSliceRange(input: []const T, lo: T, hi: T, comptime closed: bool) ?T {
            var best: ?T = null;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = rangeMask(v, lo, hi, closed);
                if (mask.any()) {
                    const chunk_max = v.reduceMaxWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    best = if (best) |current| @max(current, chunk_max) else chunk_max;
                }
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) {
                    best = if (best) |current| @max(current, input[i]) else input[i];
                }
            }
            return best;
        }

        pub inline fn maxSliceInRange(input: []const T, lo: T, hi: T) ?T {
            return maxSliceRange(input, lo, hi, false);
        }

        pub inline fn maxSliceInClosedRange(input: []const T, lo: T, hi: T) ?T {
            return maxSliceRange(input, lo, hi, true);
        }

        pub inline fn minSliceIndexWhere(input: []const T, comptime predicate: fn (T) bool) ?usize {
            var best: ?T = null;
            var best_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = v.maskFrom(predicate);
                if (mask.any()) {
                    const chunk_min = v.reduceMinWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    if (best == null or chunk_min < best.?) {
                        best = chunk_min;
                        best_index = i + v.eq(splat(chunk_min)).bitAnd(mask).firstTrue().?;
                    }
                }
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i]) and (best == null or input[i] < best.?)) {
                    best = input[i];
                    best_index = i;
                }
            }
            return if (best == null) null else best_index;
        }

        inline fn minSliceIndexRange(input: []const T, lo: T, hi: T, comptime closed: bool) ?usize {
            var best: ?T = null;
            var best_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = rangeMask(v, lo, hi, closed);
                if (mask.any()) {
                    const chunk_min = v.reduceMinWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    if (best == null or chunk_min < best.?) {
                        best = chunk_min;
                        best_index = i + v.eq(splat(chunk_min)).bitAnd(mask).firstTrue().?;
                    }
                }
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed) and (best == null or input[i] < best.?)) {
                    best = input[i];
                    best_index = i;
                }
            }
            return if (best == null) null else best_index;
        }

        pub inline fn minSliceIndexInRange(input: []const T, lo: T, hi: T) ?usize {
            return minSliceIndexRange(input, lo, hi, false);
        }

        pub inline fn minSliceIndexInClosedRange(input: []const T, lo: T, hi: T) ?usize {
            return minSliceIndexRange(input, lo, hi, true);
        }

        pub inline fn maxSliceIndexWhere(input: []const T, comptime predicate: fn (T) bool) ?usize {
            var best: ?T = null;
            var best_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = v.maskFrom(predicate);
                if (mask.any()) {
                    const chunk_max = v.reduceMaxWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    if (best == null or chunk_max > best.?) {
                        best = chunk_max;
                        best_index = i + v.eq(splat(chunk_max)).bitAnd(mask).firstTrue().?;
                    }
                }
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i]) and (best == null or input[i] > best.?)) {
                    best = input[i];
                    best_index = i;
                }
            }
            return if (best == null) null else best_index;
        }

        inline fn maxSliceIndexRange(input: []const T, lo: T, hi: T, comptime closed: bool) ?usize {
            var best: ?T = null;
            var best_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = rangeMask(v, lo, hi, closed);
                if (mask.any()) {
                    const chunk_max = v.reduceMaxWhere(mask, v.extractRuntime(mask.firstTrue().?));
                    if (best == null or chunk_max > best.?) {
                        best = chunk_max;
                        best_index = i + v.eq(splat(chunk_max)).bitAnd(mask).firstTrue().?;
                    }
                }
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed) and (best == null or input[i] > best.?)) {
                    best = input[i];
                    best_index = i;
                }
            }
            return if (best == null) null else best_index;
        }

        pub inline fn maxSliceIndexInRange(input: []const T, lo: T, hi: T) ?usize {
            return maxSliceIndexRange(input, lo, hi, false);
        }

        pub inline fn maxSliceIndexInClosedRange(input: []const T, lo: T, hi: T) ?usize {
            return maxSliceIndexRange(input, lo, hi, true);
        }

        pub inline fn slidingSumSliceAs(comptime U: type, input: []const T, output: []U, window: usize) usize {
            requireLaneType(U);
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(output.len >= out_len);
            var sum = sumSliceAs(input[0..window], U);
            output[0] = sum;
            var i: usize = 1;
            while (i < out_len) : (i += 1) {
                sum = sum + castScalar(U, input[i + window - 1]) - castScalar(U, input[i - 1]);
                output[i] = sum;
            }
            return out_len;
        }

        pub inline fn slidingSumSliceCheckedAs(comptime U: type, input: []const T, output: []U, window: usize) ?usize {
            requireLaneType(U);
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (output.len < out_len) return null;
            return slidingSumSliceAs(U, input, output, window);
        }

        /// Sliding-window arithmetic mean over `input`.
        ///
        /// Writes `input.len - window + 1` means to `output` and returns that
        /// count. The accumulator/result lane `U` is floating-point so integer
        /// inputs can produce fractional rolling means.
        pub inline fn slidingMeanSliceAs(comptime U: type, input: []const T, output: []U, window: usize) usize {
            comptime requireFloatLane(U, "slidingMeanSliceAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(output.len >= out_len);

            var sum: U = 0;
            var j: usize = 0;
            while (j < window) : (j += 1) {
                sum += castScalar(U, input[j]);
            }

            const n: U = @floatFromInt(window);
            output[0] = sum / n;
            var i: usize = 1;
            while (i < out_len) : (i += 1) {
                sum += castScalar(U, input[i + window - 1]) - castScalar(U, input[i - 1]);
                output[i] = sum / n;
            }
            return out_len;
        }

        pub inline fn slidingMeanSliceCheckedAs(comptime U: type, input: []const T, output: []U, window: usize) ?usize {
            comptime requireFloatLane(U, "slidingMeanSliceCheckedAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (output.len < out_len) return null;
            return slidingMeanSliceAs(U, input, output, window);
        }

        /// Sliding-window population variance over `input`.
        ///
        /// Uses rolling sum and sum-of-squares state. Variance is computed as
        /// `E[x²] - E[x]²` and clamped at zero to avoid tiny negative values
        /// from floating-point roundoff.
        pub inline fn slidingVarianceSliceAs(comptime U: type, input: []const T, output: []U, window: usize) usize {
            comptime requireFloatLane(U, "slidingVarianceSliceAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(output.len >= out_len);

            var sum: U = 0;
            var sum_sq: U = 0;
            var j: usize = 0;
            while (j < window) : (j += 1) {
                const value = castScalar(U, input[j]);
                sum += value;
                sum_sq += value * value;
            }

            const n: U = @floatFromInt(window);
            var mean = sum / n;
            output[0] = @max(@as(U, 0), sum_sq / n - mean * mean);
            var i: usize = 1;
            while (i < out_len) : (i += 1) {
                const added = castScalar(U, input[i + window - 1]);
                const removed = castScalar(U, input[i - 1]);
                sum += added - removed;
                sum_sq += added * added - removed * removed;
                mean = sum / n;
                output[i] = @max(@as(U, 0), sum_sq / n - mean * mean);
            }
            return out_len;
        }

        pub inline fn slidingVarianceSliceCheckedAs(comptime U: type, input: []const T, output: []U, window: usize) ?usize {
            comptime requireFloatLane(U, "slidingVarianceSliceCheckedAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (output.len < out_len) return null;
            return slidingVarianceSliceAs(U, input, output, window);
        }

        /// Sliding-window population standard deviation over `input`.
        pub inline fn slidingStddevSliceAs(comptime U: type, input: []const T, output: []U, window: usize) usize {
            const count = slidingVarianceSliceAs(U, input, output, window);
            var i: usize = 0;
            while (i < count) : (i += 1) {
                output[i] = @sqrt(output[i]);
            }
            return count;
        }

        pub inline fn slidingStddevSliceCheckedAs(comptime U: type, input: []const T, output: []U, window: usize) ?usize {
            comptime requireFloatLane(U, "slidingStddevSliceCheckedAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (output.len < out_len) return null;
            return slidingStddevSliceAs(U, input, output, window);
        }

        /// Sliding-window mean and population variance in one pass.
        ///
        /// This avoids maintaining rolling sum/sum-square state twice when a
        /// caller needs both statistics for each window.
        pub inline fn slidingMeanVarianceSliceAs(
            comptime U: type,
            input: []const T,
            mean_output: []U,
            variance_output: []U,
            window: usize,
        ) usize {
            comptime requireFloatLane(U, "slidingMeanVarianceSliceAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(mean_output.len >= out_len);
            std.debug.assert(variance_output.len >= out_len);

            var sum: U = 0;
            var sum_sq: U = 0;
            var j: usize = 0;
            while (j < window) : (j += 1) {
                const value = castScalar(U, input[j]);
                sum += value;
                sum_sq += value * value;
            }

            const n: U = @floatFromInt(window);
            var mean = sum / n;
            mean_output[0] = mean;
            variance_output[0] = @max(@as(U, 0), sum_sq / n - mean * mean);
            var i: usize = 1;
            while (i < out_len) : (i += 1) {
                const added = castScalar(U, input[i + window - 1]);
                const removed = castScalar(U, input[i - 1]);
                sum += added - removed;
                sum_sq += added * added - removed * removed;
                mean = sum / n;
                mean_output[i] = mean;
                variance_output[i] = @max(@as(U, 0), sum_sq / n - mean * mean);
            }
            return out_len;
        }

        pub inline fn slidingMeanVarianceSliceCheckedAs(
            comptime U: type,
            input: []const T,
            mean_output: []U,
            variance_output: []U,
            window: usize,
        ) ?usize {
            comptime requireFloatLane(U, "slidingMeanVarianceSliceCheckedAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (mean_output.len < out_len or variance_output.len < out_len) return null;
            return slidingMeanVarianceSliceAs(U, input, mean_output, variance_output, window);
        }

        /// Sliding-window mean and population standard deviation in one pass.
        pub inline fn slidingMeanStddevSliceAs(
            comptime U: type,
            input: []const T,
            mean_output: []U,
            stddev_output: []U,
            window: usize,
        ) usize {
            const count = slidingMeanVarianceSliceAs(U, input, mean_output, stddev_output, window);
            var i: usize = 0;
            while (i < count) : (i += 1) {
                stddev_output[i] = @sqrt(stddev_output[i]);
            }
            return count;
        }

        pub inline fn slidingMeanStddevSliceCheckedAs(
            comptime U: type,
            input: []const T,
            mean_output: []U,
            stddev_output: []U,
            window: usize,
        ) ?usize {
            comptime requireFloatLane(U, "slidingMeanStddevSliceCheckedAs");
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (mean_output.len < out_len or stddev_output.len < out_len) return null;
            return slidingMeanStddevSliceAs(U, input, mean_output, stddev_output, window);
        }

        /// Sliding-window population covariance over paired slices.
        ///
        /// Writes `lhs.len - window + 1` covariance values to `output`.
        /// Returns 0 for an empty/oversized window or insufficient `rhs`.
        pub inline fn slidingCovarianceSliceAs(comptime U: type, lhs: []const T, rhs: []const T, output: []U, window: usize) usize {
            comptime requireFloatLane(U, "slidingCovarianceSliceAs");
            if (window == 0 or lhs.len < window or rhs.len < lhs.len) return 0;
            const out_len = lhs.len - window + 1;
            std.debug.assert(output.len >= out_len);

            var sum_x: U = 0;
            var sum_y: U = 0;
            var sum_xy: U = 0;
            var j: usize = 0;
            while (j < window) : (j += 1) {
                const x = castScalar(U, lhs[j]);
                const y = castScalar(U, rhs[j]);
                sum_x += x;
                sum_y += y;
                sum_xy += x * y;
            }

            const n: U = @floatFromInt(window);
            var mean_x = sum_x / n;
            var mean_y = sum_y / n;
            output[0] = sum_xy / n - mean_x * mean_y;
            var i: usize = 1;
            while (i < out_len) : (i += 1) {
                const added_x = castScalar(U, lhs[i + window - 1]);
                const added_y = castScalar(U, rhs[i + window - 1]);
                const removed_x = castScalar(U, lhs[i - 1]);
                const removed_y = castScalar(U, rhs[i - 1]);
                sum_x += added_x - removed_x;
                sum_y += added_y - removed_y;
                sum_xy += added_x * added_y - removed_x * removed_y;
                mean_x = sum_x / n;
                mean_y = sum_y / n;
                output[i] = sum_xy / n - mean_x * mean_y;
            }
            return out_len;
        }

        pub inline fn slidingCovarianceSliceCheckedAs(comptime U: type, lhs: []const T, rhs: []const T, output: []U, window: usize) ?usize {
            comptime requireFloatLane(U, "slidingCovarianceSliceCheckedAs");
            if (window == 0 or lhs.len < window) return 0;
            if (rhs.len < lhs.len) return null;
            const out_len = lhs.len - window + 1;
            if (output.len < out_len) return null;
            return slidingCovarianceSliceAs(U, lhs, rhs, output, window);
        }

        /// Sliding-window Pearson correlation over paired slices.
        ///
        /// `zero_variance_fill` is written for windows where either side has
        /// zero variance.
        pub inline fn slidingCorrelationSliceAs(
            comptime U: type,
            lhs: []const T,
            rhs: []const T,
            output: []U,
            window: usize,
            zero_variance_fill: U,
        ) usize {
            comptime requireFloatLane(U, "slidingCorrelationSliceAs");
            if (window == 0 or lhs.len < window or rhs.len < lhs.len) return 0;
            const out_len = lhs.len - window + 1;
            std.debug.assert(output.len >= out_len);

            var sum_x: U = 0;
            var sum_y: U = 0;
            var sum_x_sq: U = 0;
            var sum_y_sq: U = 0;
            var sum_xy: U = 0;
            var j: usize = 0;
            while (j < window) : (j += 1) {
                const x = castScalar(U, lhs[j]);
                const y = castScalar(U, rhs[j]);
                sum_x += x;
                sum_y += y;
                sum_x_sq += x * x;
                sum_y_sq += y * y;
                sum_xy += x * y;
            }

            const n: U = @floatFromInt(window);
            var i: usize = 0;
            while (true) {
                const mean_x = sum_x / n;
                const mean_y = sum_y / n;
                const variance_x = @max(@as(U, 0), sum_x_sq / n - mean_x * mean_x);
                const variance_y = @max(@as(U, 0), sum_y_sq / n - mean_y * mean_y);
                const covariance = sum_xy / n - mean_x * mean_y;
                output[i] = if (variance_x == 0 or variance_y == 0)
                    zero_variance_fill
                else
                    covariance / @sqrt(variance_x * variance_y);

                i += 1;
                if (i == out_len) break;
                const added_x = castScalar(U, lhs[i + window - 1]);
                const added_y = castScalar(U, rhs[i + window - 1]);
                const removed_x = castScalar(U, lhs[i - 1]);
                const removed_y = castScalar(U, rhs[i - 1]);
                sum_x += added_x - removed_x;
                sum_y += added_y - removed_y;
                sum_x_sq += added_x * added_x - removed_x * removed_x;
                sum_y_sq += added_y * added_y - removed_y * removed_y;
                sum_xy += added_x * added_y - removed_x * removed_y;
            }
            return out_len;
        }

        pub inline fn slidingCorrelationSliceCheckedAs(
            comptime U: type,
            lhs: []const T,
            rhs: []const T,
            output: []U,
            window: usize,
            zero_variance_fill: U,
        ) ?usize {
            comptime requireFloatLane(U, "slidingCorrelationSliceCheckedAs");
            if (window == 0 or lhs.len < window) return 0;
            if (rhs.len < lhs.len) return null;
            const out_len = lhs.len - window + 1;
            if (output.len < out_len) return null;
            return slidingCorrelationSliceAs(U, lhs, rhs, output, window, zero_variance_fill);
        }

        /// Sliding-window covariance and Pearson correlation in one pass.
        pub inline fn slidingCovarianceCorrelationSliceAs(
            comptime U: type,
            lhs: []const T,
            rhs: []const T,
            covariance_output: []U,
            correlation_output: []U,
            window: usize,
            zero_variance_fill: U,
        ) usize {
            comptime requireFloatLane(U, "slidingCovarianceCorrelationSliceAs");
            if (window == 0 or lhs.len < window or rhs.len < lhs.len) return 0;
            const out_len = lhs.len - window + 1;
            std.debug.assert(covariance_output.len >= out_len);
            std.debug.assert(correlation_output.len >= out_len);

            var sum_x: U = 0;
            var sum_y: U = 0;
            var sum_x_sq: U = 0;
            var sum_y_sq: U = 0;
            var sum_xy: U = 0;
            var j: usize = 0;
            while (j < window) : (j += 1) {
                const x = castScalar(U, lhs[j]);
                const y = castScalar(U, rhs[j]);
                sum_x += x;
                sum_y += y;
                sum_x_sq += x * x;
                sum_y_sq += y * y;
                sum_xy += x * y;
            }

            const n: U = @floatFromInt(window);
            var i: usize = 0;
            while (true) {
                const mean_x = sum_x / n;
                const mean_y = sum_y / n;
                const variance_x = @max(@as(U, 0), sum_x_sq / n - mean_x * mean_x);
                const variance_y = @max(@as(U, 0), sum_y_sq / n - mean_y * mean_y);
                const covariance = sum_xy / n - mean_x * mean_y;
                covariance_output[i] = covariance;
                correlation_output[i] = if (variance_x == 0 or variance_y == 0)
                    zero_variance_fill
                else
                    covariance / @sqrt(variance_x * variance_y);

                i += 1;
                if (i == out_len) break;
                const added_x = castScalar(U, lhs[i + window - 1]);
                const added_y = castScalar(U, rhs[i + window - 1]);
                const removed_x = castScalar(U, lhs[i - 1]);
                const removed_y = castScalar(U, rhs[i - 1]);
                sum_x += added_x - removed_x;
                sum_y += added_y - removed_y;
                sum_x_sq += added_x * added_x - removed_x * removed_x;
                sum_y_sq += added_y * added_y - removed_y * removed_y;
                sum_xy += added_x * added_y - removed_x * removed_y;
            }
            return out_len;
        }

        pub inline fn slidingCovarianceCorrelationSliceCheckedAs(
            comptime U: type,
            lhs: []const T,
            rhs: []const T,
            covariance_output: []U,
            correlation_output: []U,
            window: usize,
            zero_variance_fill: U,
        ) ?usize {
            comptime requireFloatLane(U, "slidingCovarianceCorrelationSliceCheckedAs");
            if (window == 0 or lhs.len < window) return 0;
            if (rhs.len < lhs.len) return null;
            const out_len = lhs.len - window + 1;
            if (covariance_output.len < out_len or correlation_output.len < out_len) return null;
            return slidingCovarianceCorrelationSliceAs(U, lhs, rhs, covariance_output, correlation_output, window, zero_variance_fill);
        }

        /// Adjacent first differences over `input`.
        ///
        /// Writes `input[i + 1] - input[i]` into `output[i]` and returns
        /// `input.len - 1`. `U` must be signed or floating-point so decreasing
        /// unsigned inputs can still produce negative differences; choose a
        /// wide enough `U` for the expected range.
        pub inline fn adjacentDifferenceSliceAs(comptime U: type, input: []const T, output: []U) usize {
            requireSignedOrFloat(U, "adjacentDifferenceSliceAs");
            if (input.len < 2) return 0;
            const out_len = input.len - 1;
            std.debug.assert(output.len >= out_len);
            var i: usize = 0;
            while (i + lanes < input.len) : (i += lanes) {
                load(input[i + 1 ..]).cast(U).sub(load(input[i..]).cast(U)).store(output[i..]);
            }
            while (i < out_len) : (i += 1) {
                output[i] = castScalar(U, input[i + 1]) - castScalar(U, input[i]);
            }
            return out_len;
        }

        pub inline fn adjacentDifferenceSliceCheckedAs(comptime U: type, input: []const T, output: []U) ?usize {
            requireSignedOrFloat(U, "adjacentDifferenceSliceCheckedAs");
            if (input.len < 2) return 0;
            const out_len = input.len - 1;
            if (output.len < out_len) return null;
            return adjacentDifferenceSliceAs(U, input, output);
        }

        /// Sliding-window minimum over `input`.
        ///
        /// Writes `input.len - window + 1` minima to `output` and returns that
        /// count. `scratch_indexes` must have room for `input.len` indexes and
        /// is used as a monotonic deque. This is intentionally a slice-level
        /// Zig helper rather than a Highway-style lane primitive.
        pub inline fn slidingMinSlice(input: []const T, output: []T, scratch_indexes: []usize, window: usize) usize {
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(output.len >= out_len);
            std.debug.assert(scratch_indexes.len >= input.len);

            var head: usize = 0;
            var tail: usize = 0;
            for (input, 0..) |value, index| {
                while (head < tail and scratch_indexes[head] + window <= index) head += 1;
                while (head < tail and input[scratch_indexes[tail - 1]] >= value) tail -= 1;
                scratch_indexes[tail] = index;
                tail += 1;
                if (index + 1 >= window) {
                    output[index + 1 - window] = input[scratch_indexes[head]];
                }
            }
            return out_len;
        }

        pub inline fn slidingMinSliceChecked(input: []const T, output: []T, scratch_indexes: []usize, window: usize) ?usize {
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (output.len < out_len or scratch_indexes.len < input.len) return null;
            return slidingMinSlice(input, output, scratch_indexes, window);
        }

        /// Sliding-window maximum over `input`.
        ///
        /// Writes `input.len - window + 1` maxima to `output` and returns that
        /// count. `scratch_indexes` must have room for `input.len` indexes and
        /// is used as a monotonic deque.
        pub inline fn slidingMaxSlice(input: []const T, output: []T, scratch_indexes: []usize, window: usize) usize {
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(output.len >= out_len);
            std.debug.assert(scratch_indexes.len >= input.len);

            var head: usize = 0;
            var tail: usize = 0;
            for (input, 0..) |value, index| {
                while (head < tail and scratch_indexes[head] + window <= index) head += 1;
                while (head < tail and input[scratch_indexes[tail - 1]] <= value) tail -= 1;
                scratch_indexes[tail] = index;
                tail += 1;
                if (index + 1 >= window) {
                    output[index + 1 - window] = input[scratch_indexes[head]];
                }
            }
            return out_len;
        }

        pub inline fn slidingMaxSliceChecked(input: []const T, output: []T, scratch_indexes: []usize, window: usize) ?usize {
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (output.len < out_len or scratch_indexes.len < input.len) return null;
            return slidingMaxSlice(input, output, scratch_indexes, window);
        }

        /// Sliding-window min and max over `input` in one pass.
        ///
        /// Writes `input.len - window + 1` minima and maxima. `scratch_indexes`
        /// must have room for `2 * input.len` indexes and is split into two
        /// monotonic deques internally.
        pub inline fn slidingMinMaxSlice(
            input: []const T,
            min_output: []T,
            max_output: []T,
            scratch_indexes: []usize,
            window: usize,
        ) usize {
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            std.debug.assert(min_output.len >= out_len);
            std.debug.assert(max_output.len >= out_len);
            std.debug.assert(scratch_indexes.len >= input.len * 2);
            const min_indexes = scratch_indexes[0..input.len];
            const max_indexes = scratch_indexes[input.len .. input.len * 2];

            var min_head: usize = 0;
            var min_tail: usize = 0;
            var max_head: usize = 0;
            var max_tail: usize = 0;
            for (input, 0..) |value, index| {
                while (min_head < min_tail and min_indexes[min_head] + window <= index) min_head += 1;
                while (min_head < min_tail and input[min_indexes[min_tail - 1]] >= value) min_tail -= 1;
                min_indexes[min_tail] = index;
                min_tail += 1;

                while (max_head < max_tail and max_indexes[max_head] + window <= index) max_head += 1;
                while (max_head < max_tail and input[max_indexes[max_tail - 1]] <= value) max_tail -= 1;
                max_indexes[max_tail] = index;
                max_tail += 1;

                if (index + 1 >= window) {
                    const out_index = index + 1 - window;
                    min_output[out_index] = input[min_indexes[min_head]];
                    max_output[out_index] = input[max_indexes[max_head]];
                }
            }
            return out_len;
        }

        pub inline fn slidingMinMaxSliceChecked(
            input: []const T,
            min_output: []T,
            max_output: []T,
            scratch_indexes: []usize,
            window: usize,
        ) ?usize {
            if (window == 0 or input.len < window) return 0;
            const out_len = input.len - window + 1;
            if (input.len > std.math.maxInt(usize) / 2) return null;
            const scratch_len = input.len * 2;
            if (min_output.len < out_len or max_output.len < out_len or scratch_indexes.len < scratch_len) return null;
            return slidingMinMaxSlice(input, min_output, max_output, scratch_indexes, window);
        }

        pub inline fn sumSliceCompensatedAs(input: []const T, comptime U: type) U {
            comptime requireFloatLane(T, "sumSliceCompensatedAs");
            comptime requireFloatLane(U, "sumSliceCompensatedAs");
            var sum: U = 0;
            var correction: U = 0;
            for (input) |item| {
                const value: U = @floatCast(item);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        pub inline fn dotSliceAs(lhs: []const T, rhs: []const T, comptime U: type) U {
            requireLaneType(U);
            std.debug.assert(rhs.len >= lhs.len);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                total += load(lhs[i..]).dotAs(load(rhs[i..]), U);
            }
            while (i < lhs.len) : (i += 1) {
                total += castScalar(U, lhs[i]) * castScalar(U, rhs[i]);
            }
            return total;
        }

        pub inline fn dotSliceWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) U {
            requireLaneType(U);
            std.debug.assert(rhs.len >= lhs.len);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                const a = load(lhs[i..]);
                const b = load(rhs[i..]);
                total += a.dotWhereAs(b, a.zipMask(b, predicate), U);
            }
            while (i < lhs.len) : (i += 1) {
                if (predicate(lhs[i], rhs[i])) total += castScalar(U, lhs[i]) * castScalar(U, rhs[i]);
            }
            return total;
        }

        pub inline fn squaredNormSliceAs(input: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "squaredNormSliceAs");
            comptime requireFloatLane(U, "squaredNormSliceAs");
            if (input.len == 0) return null;
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).squaredNormAs(U);
            }
            while (i < input.len) : (i += 1) {
                const value: U = @floatCast(input[i]);
                total += value * value;
            }
            return total;
        }

        pub inline fn squaredNormSliceWhereAs(input: []const T, comptime predicate: fn (T) bool, comptime U: type) ?U {
            comptime requireFloatLane(T, "squaredNormSliceWhereAs");
            comptime requireFloatLane(U, "squaredNormSliceWhereAs");
            if (input.len == 0) return null;
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                total += v.squaredNormWhereAs(v.maskFrom(predicate), U);
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    const value: U = @floatCast(input[i]);
                    total += value * value;
                }
            }
            return total;
        }

        pub inline fn normL2SliceWhereAs(input: []const T, comptime predicate: fn (T) bool, comptime U: type) ?U {
            const squared = squaredNormSliceWhereAs(input, predicate, U) orelse return null;
            return @sqrt(squared);
        }

        pub inline fn squaredDistanceSliceWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) ?U {
            comptime requireFloatLane(T, "squaredDistanceSliceWhereAs");
            comptime requireFloatLane(U, "squaredDistanceSliceWhereAs");
            if (lhs.len == 0 or rhs.len < lhs.len) return null;
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                const a = load(lhs[i..]);
                const b = load(rhs[i..]);
                total += a.squaredDistanceWhereAs(b, a.zipMask(b, predicate), U);
            }
            while (i < lhs.len) : (i += 1) {
                if (predicate(lhs[i], rhs[i])) {
                    const diff = @as(U, @floatCast(lhs[i])) - @as(U, @floatCast(rhs[i]));
                    total += diff * diff;
                }
            }
            return total;
        }

        pub inline fn euclideanDistanceSliceWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) ?U {
            const squared = squaredDistanceSliceWhereAs(lhs, rhs, predicate, U) orelse return null;
            return @sqrt(squared);
        }

        pub inline fn manhattanDistanceSliceWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) ?U {
            comptime requireFloatLane(T, "manhattanDistanceSliceWhereAs");
            comptime requireFloatLane(U, "manhattanDistanceSliceWhereAs");
            if (lhs.len == 0 or rhs.len < lhs.len) return null;
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                const a = load(lhs[i..]);
                const b = load(rhs[i..]);
                total += a.manhattanDistanceWhereAs(b, a.zipMask(b, predicate), U);
            }
            while (i < lhs.len) : (i += 1) {
                if (predicate(lhs[i], rhs[i])) {
                    total += @abs(@as(U, @floatCast(lhs[i])) - @as(U, @floatCast(rhs[i])));
                }
            }
            return total;
        }

        pub inline fn absDiffSliceSumAs(lhs: []const T, rhs: []const T, comptime U: type) U {
            requireLaneType(U);
            std.debug.assert(rhs.len >= lhs.len);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                total += load(lhs[i..]).absDiffAs(load(rhs[i..]), U).reduceAdd();
            }
            while (i < lhs.len) : (i += 1) {
                total += absDiffScalarAs(U, lhs[i], rhs[i]);
            }
            return total;
        }

        pub inline fn absDiffSliceSumWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) U {
            requireLaneType(U);
            std.debug.assert(rhs.len >= lhs.len);
            var total: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                const a = load(lhs[i..]);
                const b = load(rhs[i..]);
                total += a.absDiffSumWhereAs(b, a.zipMask(b, predicate), U);
            }
            while (i < lhs.len) : (i += 1) {
                if (predicate(lhs[i], rhs[i])) total += absDiffScalarAs(U, lhs[i], rhs[i]);
            }
            return total;
        }

        pub inline fn dotSliceCompensatedAs(lhs: []const T, rhs: []const T, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "dotSliceCompensatedAs");
            comptime requireFloatLane(U, "dotSliceCompensatedAs");
            std.debug.assert(rhs.len >= lhs.len);
            var sum: U = 0;
            var correction: U = 0;
            for (lhs, rhs[0..lhs.len]) |a, b| {
                const value: U = @as(U, @floatCast(a)) * @as(U, @floatCast(b));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        pub inline fn squaredDistanceSliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "squaredDistanceSliceAs");
            comptime requireFloatLane(U, "squaredDistanceSliceAs");
            if (lhs.len == 0 or rhs.len < lhs.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (lhs, rhs[0..lhs.len]) |a, b| {
                const diff = @as(U, @floatCast(a)) - @as(U, @floatCast(b));
                const value = diff * diff;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        pub inline fn euclideanDistanceSliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            const squared = squaredDistanceSliceAs(lhs, rhs, U) orelse return null;
            return @sqrt(squared);
        }

        pub inline fn manhattanDistanceSliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "manhattanDistanceSliceAs");
            comptime requireFloatLane(U, "manhattanDistanceSliceAs");
            if (lhs.len == 0 or rhs.len < lhs.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (lhs, rhs[0..lhs.len]) |a, b| {
                const value = @abs(@as(U, @floatCast(a)) - @as(U, @floatCast(b)));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        pub inline fn normL2SliceAs(input: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "normL2SliceAs");
            comptime requireFloatLane(U, "normL2SliceAs");
            if (input.len == 0) return null;
            return @sqrt(dotSliceCompensatedAs(input, input, U));
        }

        pub inline fn normL1SliceAs(input: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "normL1SliceAs");
            comptime requireFloatLane(U, "normL1SliceAs");
            if (input.len == 0) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (input) |item| {
                const value = @abs(@as(U, @floatCast(item)));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        /// L2-normalizes `input` into `output`.
        ///
        /// Empty input writes nothing. A zero-norm input writes `zero_fill` for
        /// each lane so callers can choose the policy for degenerate vectors.
        pub inline fn normalizeL2SliceAs(input: []const T, output: []T, comptime U: type, zero_fill: T) usize {
            comptime requireFloatLane(T, "normalizeL2SliceAs");
            comptime requireFloatLane(U, "normalizeL2SliceAs");
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= input.len);
            const norm = normL2SliceAs(input, U).?;
            if (norm == 0) {
                for (output[0..input.len]) |*dest| dest.* = zero_fill;
                return input.len;
            }

            const norm_v = splat(@as(T, @floatCast(norm)));
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).div(norm_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = @as(T, @floatCast(@as(U, @floatCast(input[i])) / norm));
            }
            return input.len;
        }

        pub inline fn normalizeL2SliceCheckedAs(input: []const T, output: []T, comptime U: type, zero_fill: T) ?usize {
            comptime requireFloatLane(T, "normalizeL2SliceCheckedAs");
            comptime requireFloatLane(U, "normalizeL2SliceCheckedAs");
            if (output.len < input.len) return null;
            return normalizeL2SliceAs(input, output, U, zero_fill);
        }

        /// L2-normalizes every row in a flat row-major matrix into `output`.
        ///
        /// `input` contains `row_count * dimension` values. Empty input or
        /// invalid dimensions write nothing and return 0. A zero-norm row
        /// writes `zero_fill` for that row so callers can choose their
        /// degenerate-vector policy.
        pub inline fn normalizeL2RowsSliceAs(
            input: []const T,
            dimension: usize,
            output: []T,
            comptime U: type,
            zero_fill: T,
        ) usize {
            comptime requireFloatLane(T, "normalizeL2RowsSliceAs");
            comptime requireFloatLane(U, "normalizeL2RowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            std.debug.assert(output.len >= input.len);
            const rows = input.len / dimension;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                _ = normalizeL2SliceAs(input[start..][0..dimension], output[start..][0..dimension], U, zero_fill);
            }
            return input.len;
        }

        pub inline fn normalizeL2RowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            output: []T,
            comptime U: type,
            zero_fill: T,
        ) ?usize {
            comptime requireFloatLane(T, "normalizeL2RowsSliceCheckedAs");
            comptime requireFloatLane(U, "normalizeL2RowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (output.len < input.len) return null;
            return normalizeL2RowsSliceAs(input, dimension, output, U, zero_fill);
        }

        pub inline fn cosineSimilaritySliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "cosineSimilaritySliceAs");
            comptime requireFloatLane(U, "cosineSimilaritySliceAs");
            if (lhs.len == 0 or rhs.len < lhs.len) return null;
            const dot_product = dotSliceCompensatedAs(lhs, rhs[0..lhs.len], U);
            const lhs_norm = normL2SliceAs(lhs, U).?;
            const rhs_norm = normL2SliceAs(rhs[0..lhs.len], U).?;
            if (lhs_norm == 0 or rhs_norm == 0) return null;
            return dot_product / (lhs_norm * rhs_norm);
        }

        pub inline fn cosineSimilaritySliceWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) ?U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "cosineSimilaritySliceWhereAs");
            comptime requireFloatLane(U, "cosineSimilaritySliceWhereAs");
            if (lhs.len == 0 or rhs.len < lhs.len) return null;
            var dot_product: U = 0;
            var lhs_norm_squared: U = 0;
            var rhs_norm_squared: U = 0;
            var i: usize = 0;
            while (i + lanes <= lhs.len) : (i += lanes) {
                const a = load(lhs[i..]);
                const b = load(rhs[i..]);
                const mask = a.zipMask(b, predicate);
                dot_product += a.dotWhereAs(b, mask, U);
                lhs_norm_squared += a.dotWhereAs(a, mask, U);
                rhs_norm_squared += b.dotWhereAs(b, mask, U);
            }
            while (i < lhs.len) : (i += 1) {
                if (predicate(lhs[i], rhs[i])) {
                    const a = @as(U, @floatCast(lhs[i]));
                    const b = @as(U, @floatCast(rhs[i]));
                    dot_product += a * b;
                    lhs_norm_squared += a * a;
                    rhs_norm_squared += b * b;
                }
            }
            if (lhs_norm_squared == 0 or rhs_norm_squared == 0) return null;
            return dot_product / @sqrt(lhs_norm_squared * rhs_norm_squared);
        }

        pub inline fn cosineDistanceSliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            const similarity = cosineSimilaritySliceAs(lhs, rhs, U) orelse return null;
            return 1 - similarity;
        }

        pub inline fn cosineDistanceSliceWhereAs(lhs: []const T, rhs: []const T, comptime predicate: fn (T, T) bool, comptime U: type) ?U {
            const similarity = cosineSimilaritySliceWhereAs(lhs, rhs, predicate, U) orelse return null;
            return 1 - similarity;
        }

        pub fn NearestNeighbor(comptime U: type) type {
            comptime requireFloatLane(U, "NearestNeighbor");
            return struct {
                index: usize,
                score: U,
            };
        }

        /// Scores every row in a flat row-major candidate matrix by squared
        /// Euclidean distance from `query`.
        ///
        /// Writes one score per candidate row and returns the number of rows
        /// scored. Returns 0 for invalid dimensions, short query, empty
        /// candidates, or non-integral row-major candidate input.
        pub inline fn scoreSquaredDistanceRowsSliceAs(
            query: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
        ) usize {
            comptime requireFloatLane(T, "scoreSquaredDistanceRowsSliceAs");
            comptime requireFloatLane(U, "scoreSquaredDistanceRowsSliceAs");
            if (dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return 0;
            const rows = candidates.len / dimension;
            std.debug.assert(output.len >= rows);
            const query_view = query[0..dimension];
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                output[row] = squaredDistanceSliceAs(query_view, candidates[start .. start + dimension], U).?;
            }
            return rows;
        }

        pub inline fn scoreSquaredDistanceRowsSliceCheckedAs(
            query: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
        ) ?usize {
            comptime requireFloatLane(T, "scoreSquaredDistanceRowsSliceCheckedAs");
            comptime requireFloatLane(U, "scoreSquaredDistanceRowsSliceCheckedAs");
            if (dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return 0;
            const rows = candidates.len / dimension;
            if (output.len < rows) return null;
            return scoreSquaredDistanceRowsSliceAs(query, candidates, dimension, U, output);
        }

        /// Scores every row in a flat row-major candidate matrix by cosine
        /// similarity from `query`.
        ///
        /// `zero_norm_fill` is written for rows where either the query or
        /// candidate has zero L2 norm.
        pub inline fn scoreCosineSimilarityRowsSliceAs(
            query: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
            zero_norm_fill: U,
        ) usize {
            comptime requireFloatLane(T, "scoreCosineSimilarityRowsSliceAs");
            comptime requireFloatLane(U, "scoreCosineSimilarityRowsSliceAs");
            if (dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return 0;
            const rows = candidates.len / dimension;
            std.debug.assert(output.len >= rows);
            const query_view = query[0..dimension];
            const query_norm = normL2SliceAs(query_view, U).?;
            if (query_norm == 0) {
                for (output[0..rows]) |*score| score.* = zero_norm_fill;
                return rows;
            }
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                const candidate = candidates[start .. start + dimension];
                const candidate_norm = normL2SliceAs(candidate, U).?;
                if (candidate_norm == 0) {
                    output[row] = zero_norm_fill;
                } else {
                    const dot_product = dotSliceCompensatedAs(query_view, candidate, U);
                    output[row] = dot_product / (query_norm * candidate_norm);
                }
            }
            return rows;
        }

        pub inline fn scoreCosineSimilarityRowsSliceCheckedAs(
            query: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
            zero_norm_fill: U,
        ) ?usize {
            comptime requireFloatLane(T, "scoreCosineSimilarityRowsSliceCheckedAs");
            comptime requireFloatLane(U, "scoreCosineSimilarityRowsSliceCheckedAs");
            if (dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return 0;
            const rows = candidates.len / dimension;
            if (output.len < rows) return null;
            return scoreCosineSimilarityRowsSliceAs(query, candidates, dimension, U, output, zero_norm_fill);
        }

        /// Scores every query row against every candidate row by squared
        /// Euclidean distance.
        ///
        /// `queries` and `candidates` are flat row-major matrices with the same
        /// row width `dimension`. Scores are written row-major by query:
        /// `output[query_row * candidate_rows + candidate_row]`.
        pub inline fn scoreSquaredDistanceMatrixSliceAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
        ) usize {
            comptime requireFloatLane(T, "scoreSquaredDistanceMatrixSliceAs");
            comptime requireFloatLane(U, "scoreSquaredDistanceMatrixSliceAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            const candidate_rows = candidates.len / dimension;
            const score_count = query_rows * candidate_rows;
            std.debug.assert(output.len >= score_count);
            var query_row: usize = 0;
            while (query_row < query_rows) : (query_row += 1) {
                const query_start = query_row * dimension;
                _ = scoreSquaredDistanceRowsSliceAs(
                    queries[query_start .. query_start + dimension],
                    candidates,
                    dimension,
                    U,
                    output[query_row * candidate_rows ..][0..candidate_rows],
                );
            }
            return score_count;
        }

        pub inline fn scoreSquaredDistanceMatrixSliceCheckedAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
        ) ?usize {
            comptime requireFloatLane(T, "scoreSquaredDistanceMatrixSliceCheckedAs");
            comptime requireFloatLane(U, "scoreSquaredDistanceMatrixSliceCheckedAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            const candidate_rows = candidates.len / dimension;
            if (query_rows > std.math.maxInt(usize) / candidate_rows) return null;
            const score_count = query_rows * candidate_rows;
            if (output.len < score_count) return null;
            return scoreSquaredDistanceMatrixSliceAs(queries, candidates, dimension, U, output);
        }

        /// Scores every query row against every candidate row by cosine
        /// similarity. `zero_norm_fill` is written when either row has zero
        /// norm.
        pub inline fn scoreCosineSimilarityMatrixSliceAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
            zero_norm_fill: U,
        ) usize {
            comptime requireFloatLane(T, "scoreCosineSimilarityMatrixSliceAs");
            comptime requireFloatLane(U, "scoreCosineSimilarityMatrixSliceAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            const candidate_rows = candidates.len / dimension;
            const score_count = query_rows * candidate_rows;
            std.debug.assert(output.len >= score_count);
            var query_row: usize = 0;
            while (query_row < query_rows) : (query_row += 1) {
                const query_start = query_row * dimension;
                _ = scoreCosineSimilarityRowsSliceAs(
                    queries[query_start .. query_start + dimension],
                    candidates,
                    dimension,
                    U,
                    output[query_row * candidate_rows ..][0..candidate_rows],
                    zero_norm_fill,
                );
            }
            return score_count;
        }

        pub inline fn scoreCosineSimilarityMatrixSliceCheckedAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []U,
            zero_norm_fill: U,
        ) ?usize {
            comptime requireFloatLane(T, "scoreCosineSimilarityMatrixSliceCheckedAs");
            comptime requireFloatLane(U, "scoreCosineSimilarityMatrixSliceCheckedAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            const candidate_rows = candidates.len / dimension;
            if (query_rows > std.math.maxInt(usize) / candidate_rows) return null;
            const score_count = query_rows * candidate_rows;
            if (output.len < score_count) return null;
            return scoreCosineSimilarityMatrixSliceAs(queries, candidates, dimension, U, output, zero_norm_fill);
        }

        /// Finds the nearest candidate row for every query row by squared
        /// Euclidean distance.
        ///
        /// Writes one result per query row and returns the number of query rows
        /// processed.
        pub inline fn nearestSquaredDistanceMatrixSliceAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []NearestNeighbor(U),
        ) usize {
            comptime requireFloatLane(T, "nearestSquaredDistanceMatrixSliceAs");
            comptime requireFloatLane(U, "nearestSquaredDistanceMatrixSliceAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            std.debug.assert(output.len >= query_rows);
            var query_row: usize = 0;
            while (query_row < query_rows) : (query_row += 1) {
                const query_start = query_row * dimension;
                output[query_row] = nearestSquaredDistanceSliceAs(
                    queries[query_start .. query_start + dimension],
                    candidates,
                    dimension,
                    U,
                ).?;
            }
            return query_rows;
        }

        pub inline fn nearestSquaredDistanceMatrixSliceCheckedAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []NearestNeighbor(U),
        ) ?usize {
            comptime requireFloatLane(T, "nearestSquaredDistanceMatrixSliceCheckedAs");
            comptime requireFloatLane(U, "nearestSquaredDistanceMatrixSliceCheckedAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            if (output.len < query_rows) return null;
            return nearestSquaredDistanceMatrixSliceAs(queries, candidates, dimension, U, output);
        }

        /// Finds the nearest candidate row for every query row by maximum
        /// cosine similarity.
        ///
        /// Writes one optional result per query row; zero-norm queries or query
        /// rows with no non-zero candidates receive null.
        pub inline fn nearestCosineSimilarityMatrixSliceAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []?NearestNeighbor(U),
        ) usize {
            comptime requireFloatLane(T, "nearestCosineSimilarityMatrixSliceAs");
            comptime requireFloatLane(U, "nearestCosineSimilarityMatrixSliceAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            std.debug.assert(output.len >= query_rows);
            var query_row: usize = 0;
            while (query_row < query_rows) : (query_row += 1) {
                const query_start = query_row * dimension;
                output[query_row] = nearestCosineSimilaritySliceAs(
                    queries[query_start .. query_start + dimension],
                    candidates,
                    dimension,
                    U,
                );
            }
            return query_rows;
        }

        pub inline fn nearestCosineSimilarityMatrixSliceCheckedAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []?NearestNeighbor(U),
        ) ?usize {
            comptime requireFloatLane(T, "nearestCosineSimilarityMatrixSliceCheckedAs");
            comptime requireFloatLane(U, "nearestCosineSimilarityMatrixSliceCheckedAs");
            if (dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            if (output.len < query_rows) return null;
            return nearestCosineSimilarityMatrixSliceAs(queries, candidates, dimension, U, output);
        }

        /// Writes up to `per_query` nearest rows for each query row by squared
        /// Euclidean distance.
        ///
        /// Results for query `q` are stored in
        /// `output[q * per_query ..][0..counts[q]]`, ordered nearest first.
        /// Returns the number of query rows processed.
        pub inline fn topKNearestSquaredDistanceMatrixSliceAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            per_query: usize,
            output: []NearestNeighbor(U),
            counts: []usize,
        ) usize {
            comptime requireFloatLane(T, "topKNearestSquaredDistanceMatrixSliceAs");
            comptime requireFloatLane(U, "topKNearestSquaredDistanceMatrixSliceAs");
            if (per_query == 0 or dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            std.debug.assert(counts.len >= query_rows);
            std.debug.assert(output.len >= query_rows * per_query);
            var query_row: usize = 0;
            while (query_row < query_rows) : (query_row += 1) {
                const query_start = query_row * dimension;
                counts[query_row] = topKNearestSquaredDistanceSliceAs(
                    queries[query_start .. query_start + dimension],
                    candidates,
                    dimension,
                    U,
                    output[query_row * per_query ..][0..per_query],
                );
            }
            return query_rows;
        }

        pub inline fn topKNearestSquaredDistanceMatrixSliceCheckedAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            per_query: usize,
            output: []NearestNeighbor(U),
            counts: []usize,
        ) ?usize {
            comptime requireFloatLane(T, "topKNearestSquaredDistanceMatrixSliceCheckedAs");
            comptime requireFloatLane(U, "topKNearestSquaredDistanceMatrixSliceCheckedAs");
            if (per_query == 0 or dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            if (query_rows > std.math.maxInt(usize) / per_query) return null;
            const output_count = query_rows * per_query;
            if (counts.len < query_rows or output.len < output_count) return null;
            return topKNearestSquaredDistanceMatrixSliceAs(queries, candidates, dimension, U, per_query, output, counts);
        }

        /// Writes up to `per_query` nearest rows for each query row by cosine
        /// similarity. Query rows with zero norm, or with no non-zero
        /// candidates, receive `counts[q] == 0`.
        pub inline fn topKNearestCosineSimilarityMatrixSliceAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            per_query: usize,
            output: []NearestNeighbor(U),
            counts: []usize,
        ) usize {
            comptime requireFloatLane(T, "topKNearestCosineSimilarityMatrixSliceAs");
            comptime requireFloatLane(U, "topKNearestCosineSimilarityMatrixSliceAs");
            if (per_query == 0 or dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            std.debug.assert(counts.len >= query_rows);
            std.debug.assert(output.len >= query_rows * per_query);
            var query_row: usize = 0;
            while (query_row < query_rows) : (query_row += 1) {
                const query_start = query_row * dimension;
                counts[query_row] = topKNearestCosineSimilaritySliceAs(
                    queries[query_start .. query_start + dimension],
                    candidates,
                    dimension,
                    U,
                    output[query_row * per_query ..][0..per_query],
                );
            }
            return query_rows;
        }

        pub inline fn topKNearestCosineSimilarityMatrixSliceCheckedAs(
            queries: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            per_query: usize,
            output: []NearestNeighbor(U),
            counts: []usize,
        ) ?usize {
            comptime requireFloatLane(T, "topKNearestCosineSimilarityMatrixSliceCheckedAs");
            comptime requireFloatLane(U, "topKNearestCosineSimilarityMatrixSliceCheckedAs");
            if (per_query == 0 or dimension == 0 or queries.len < dimension or candidates.len < dimension or queries.len % dimension != 0 or candidates.len % dimension != 0) return 0;
            const query_rows = queries.len / dimension;
            if (query_rows > std.math.maxInt(usize) / per_query) return null;
            const output_count = query_rows * per_query;
            if (counts.len < query_rows or output.len < output_count) return null;
            return topKNearestCosineSimilarityMatrixSliceAs(queries, candidates, dimension, U, per_query, output, counts);
        }

        /// Finds the nearest row in a flat row-major candidate matrix by
        /// squared Euclidean distance.
        ///
        /// `dimension` is the row width. `query[0..dimension]` is compared with
        /// each row of `candidates`; `score` is the squared distance. Ties keep
        /// the earliest row. Returns null for empty/invalid dimensions, short
        /// query, empty candidates, or non-integral row-major candidate input.
        pub inline fn nearestSquaredDistanceSliceAs(query: []const T, candidates: []const T, dimension: usize, comptime U: type) ?NearestNeighbor(U) {
            comptime requireFloatLane(T, "nearestSquaredDistanceSliceAs");
            comptime requireFloatLane(U, "nearestSquaredDistanceSliceAs");
            if (dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return null;
            const rows = candidates.len / dimension;
            var best_index: usize = 0;
            var best_score = squaredDistanceSliceAs(query[0..dimension], candidates[0..dimension], U).?;
            var row: usize = 1;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                const score = squaredDistanceSliceAs(query[0..dimension], candidates[start .. start + dimension], U).?;
                if (score < best_score) {
                    best_score = score;
                    best_index = row;
                }
            }
            return .{ .index = best_index, .score = best_score };
        }

        /// Finds the nearest row by maximum cosine similarity.
        ///
        /// `score` is the cosine similarity. Zero-norm candidate rows are
        /// skipped; a zero-norm query or all-zero candidates return null.
        pub inline fn nearestCosineSimilaritySliceAs(query: []const T, candidates: []const T, dimension: usize, comptime U: type) ?NearestNeighbor(U) {
            comptime requireFloatLane(T, "nearestCosineSimilaritySliceAs");
            comptime requireFloatLane(U, "nearestCosineSimilaritySliceAs");
            if (dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return null;
            const query_view = query[0..dimension];
            const query_norm = normL2SliceAs(query_view, U).?;
            if (query_norm == 0) return null;

            const rows = candidates.len / dimension;
            var best: ?NearestNeighbor(U) = null;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                const candidate = candidates[start .. start + dimension];
                const candidate_norm = normL2SliceAs(candidate, U).?;
                if (candidate_norm == 0) continue;
                const dot_product = dotSliceCompensatedAs(query_view, candidate, U);
                const score = dot_product / (query_norm * candidate_norm);
                if (best == null or score > best.?.score) {
                    best = .{ .index = row, .score = score };
                }
            }
            return best;
        }

        /// Writes up to `output.len` nearest rows by squared Euclidean
        /// distance, ordered from nearest to farthest. Ties keep earlier rows.
        pub inline fn topKNearestSquaredDistanceSliceAs(
            query: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []NearestNeighbor(U),
        ) usize {
            comptime requireFloatLane(T, "topKNearestSquaredDistanceSliceAs");
            comptime requireFloatLane(U, "topKNearestSquaredDistanceSliceAs");
            if (output.len == 0 or dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return 0;
            const rows = candidates.len / dimension;
            const query_view = query[0..dimension];
            var written: usize = 0;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                const score = squaredDistanceSliceAs(query_view, candidates[start .. start + dimension], U).?;
                if (written < output.len) {
                    var insert = written;
                    output[insert] = .{ .index = row, .score = score };
                    written += 1;
                    while (insert > 0 and output[insert - 1].score > output[insert].score) : (insert -= 1) {
                        std.mem.swap(NearestNeighbor(U), &output[insert - 1], &output[insert]);
                    }
                } else if (score < output[written - 1].score) {
                    var insert = written - 1;
                    output[insert] = .{ .index = row, .score = score };
                    while (insert > 0 and output[insert - 1].score > output[insert].score) : (insert -= 1) {
                        std.mem.swap(NearestNeighbor(U), &output[insert - 1], &output[insert]);
                    }
                }
            }
            return written;
        }

        /// Writes up to `output.len` nearest rows by cosine similarity, ordered
        /// from highest to lowest similarity. Zero-norm candidates are skipped.
        pub inline fn topKNearestCosineSimilaritySliceAs(
            query: []const T,
            candidates: []const T,
            dimension: usize,
            comptime U: type,
            output: []NearestNeighbor(U),
        ) usize {
            comptime requireFloatLane(T, "topKNearestCosineSimilaritySliceAs");
            comptime requireFloatLane(U, "topKNearestCosineSimilaritySliceAs");
            if (output.len == 0 or dimension == 0 or query.len < dimension or candidates.len < dimension or candidates.len % dimension != 0) return 0;
            const query_view = query[0..dimension];
            const query_norm = normL2SliceAs(query_view, U).?;
            if (query_norm == 0) return 0;
            const rows = candidates.len / dimension;
            var written: usize = 0;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                const candidate = candidates[start .. start + dimension];
                const candidate_norm = normL2SliceAs(candidate, U).?;
                if (candidate_norm == 0) continue;
                const dot_product = dotSliceCompensatedAs(query_view, candidate, U);
                const score = dot_product / (query_norm * candidate_norm);
                if (written < output.len) {
                    var insert = written;
                    output[insert] = .{ .index = row, .score = score };
                    written += 1;
                    while (insert > 0 and output[insert - 1].score < output[insert].score) : (insert -= 1) {
                        std.mem.swap(NearestNeighbor(U), &output[insert - 1], &output[insert]);
                    }
                } else if (score > output[written - 1].score) {
                    var insert = written - 1;
                    output[insert] = .{ .index = row, .score = score };
                    while (insert > 0 and output[insert - 1].score < output[insert].score) : (insert -= 1) {
                        std.mem.swap(NearestNeighbor(U), &output[insert - 1], &output[insert]);
                    }
                }
            }
            return written;
        }

        pub inline fn meanSliceAs(input: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "meanSliceAs");
            comptime requireFloatLane(U, "meanSliceAs");
            if (input.len == 0) return null;
            return sumSliceCompensatedAs(input, U) / @as(U, @floatFromInt(input.len));
        }

        pub inline fn varianceSliceAs(input: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "varianceSliceAs");
            comptime requireFloatLane(U, "varianceSliceAs");
            const mean = meanSliceAs(input, U) orelse return null;
            var sum_sq: U = 0;
            var correction: U = 0;
            for (input) |item| {
                const centered = @as(U, @floatCast(item)) - mean;
                const value = centered * centered;
                const next = sum_sq + value;
                if (@abs(sum_sq) >= @abs(value)) {
                    correction += (sum_sq - next) + value;
                } else {
                    correction += (value - next) + sum_sq;
                }
                sum_sq = next;
            }
            return (sum_sq + correction) / @as(U, @floatFromInt(input.len));
        }

        pub inline fn stddevSliceAs(input: []const T, comptime U: type) ?U {
            const variance = varianceSliceAs(input, U) orelse return null;
            return @sqrt(variance);
        }

        pub fn SummaryStats(comptime U: type) type {
            comptime requireFloatLane(U, "SummaryStats");
            return struct {
                count: usize,
                min: T,
                max: T,
                sum: U,
                mean: U,
                variance: U,
                stddev: U,
            };
        }

        pub fn WeightedSummaryStats(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedSummaryStats");
            return struct {
                count: usize,
                weight_sum: U,
                min: T,
                max: T,
                weighted_sum: U,
                mean: U,
                variance: U,
                stddev: U,
            };
        }

        /// Fused population summary statistics in one vectorized slice pass.
        ///
        /// The accumulator/result lane `U` is floating-point, so integer input
        /// can be summarized without losing fractional means. Variance uses the
        /// single-pass `E[x²] - E[x]²` form and is clamped at zero for tiny
        /// roundoff underflow; use `varianceSliceAs` when compensated
        /// two-pass variance is more important than a fused pipeline.
        pub inline fn summaryStatsSliceAs(input: []const T, comptime U: type) ?SummaryStats(U) {
            comptime requireFloatLane(U, "summaryStatsSliceAs");
            if (input.len == 0) return null;

            const Wide = Vec(U, lanes);
            var sum_v = Wide.zero();
            var sum_sq_v = Wide.zero();
            var min_value = input[0];
            var max_value = input[0];

            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                min_value = @min(min_value, v.reduceMin());
                max_value = @max(max_value, v.reduceMax());
                const wide = v.cast(U);
                sum_v = sum_v.add(wide);
                sum_sq_v = sum_sq_v.add(wide.mul(wide));
            }

            var sum = sum_v.reduceAdd();
            var sum_sq = sum_sq_v.reduceAdd();
            while (i < input.len) : (i += 1) {
                min_value = @min(min_value, input[i]);
                max_value = @max(max_value, input[i]);
                const value = castScalar(U, input[i]);
                sum += value;
                sum_sq += value * value;
            }

            const n: U = @floatFromInt(input.len);
            const mean = sum / n;
            const variance = @max(@as(U, 0), sum_sq / n - mean * mean);
            return .{
                .count = input.len,
                .min = min_value,
                .max = max_value,
                .sum = sum,
                .mean = mean,
                .variance = variance,
                .stddev = @sqrt(variance),
            };
        }

        /// Fused population summary statistics for every row in a flat
        /// row-major matrix.
        ///
        /// `input` contains `row_count * dimension` values and `output`
        /// receives one summary per row. Empty input or invalid dimensions
        /// write nothing and return 0.
        pub inline fn summaryStatsRowsSliceAs(
            input: []const T,
            dimension: usize,
            comptime U: type,
            output: []SummaryStats(U),
        ) usize {
            comptime requireFloatLane(U, "summaryStatsRowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            const rows = input.len / dimension;
            std.debug.assert(output.len >= rows);
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                output[row] = summaryStatsSliceAs(input[start..][0..dimension], U).?;
            }
            return rows;
        }

        pub inline fn summaryStatsRowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            comptime U: type,
            output: []SummaryStats(U),
        ) ?usize {
            comptime requireFloatLane(U, "summaryStatsRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            const rows = input.len / dimension;
            if (output.len < rows) return null;
            return summaryStatsRowsSliceAs(input, dimension, U, output);
        }

        /// Writes mean and variance for every row in a flat row-major matrix.
        ///
        /// `input` contains `row_count * dimension` values. Empty input or
        /// invalid dimensions write nothing and return 0.
        pub inline fn meanVarianceRowsSliceAs(
            input: []const T,
            dimension: usize,
            comptime U: type,
            mean_output: []U,
            variance_output: []U,
        ) usize {
            comptime requireFloatLane(U, "meanVarianceRowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            const rows = input.len / dimension;
            std.debug.assert(mean_output.len >= rows);
            std.debug.assert(variance_output.len >= rows);
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                const stats = summaryStatsSliceAs(input[start..][0..dimension], U).?;
                mean_output[row] = stats.mean;
                variance_output[row] = stats.variance;
            }
            return rows;
        }

        pub inline fn meanVarianceRowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            comptime U: type,
            mean_output: []U,
            variance_output: []U,
        ) ?usize {
            comptime requireFloatLane(U, "meanVarianceRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            const rows = input.len / dimension;
            if (mean_output.len < rows or variance_output.len < rows) return null;
            return meanVarianceRowsSliceAs(input, dimension, U, mean_output, variance_output);
        }

        /// Writes mean and standard deviation for every row in a flat
        /// row-major matrix.
        ///
        /// `input` contains `row_count * dimension` values. Empty input or
        /// invalid dimensions write nothing and return 0.
        pub inline fn meanStddevRowsSliceAs(
            input: []const T,
            dimension: usize,
            comptime U: type,
            mean_output: []U,
            stddev_output: []U,
        ) usize {
            const rows = meanVarianceRowsSliceAs(input, dimension, U, mean_output, stddev_output);
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                stddev_output[row] = @sqrt(stddev_output[row]);
            }
            return rows;
        }

        pub inline fn meanStddevRowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            comptime U: type,
            mean_output: []U,
            stddev_output: []U,
        ) ?usize {
            comptime requireFloatLane(U, "meanStddevRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            const rows = input.len / dimension;
            if (mean_output.len < rows or stddev_output.len < rows) return null;
            return meanStddevRowsSliceAs(input, dimension, U, mean_output, stddev_output);
        }

        /// Fused weighted population summary statistics in one vectorized
        /// slice pass.
        ///
        /// Weights share the input lane type and are accumulated as `U`.
        /// Negative weights are invalid and return null. Zero-weight lanes do
        /// not contribute to `count`, min/max, weighted sum, mean, or variance.
        /// Returns null for empty input, insufficient weights, all-zero
        /// weights, or any negative weight.
        pub inline fn weightedSummaryStatsSliceAs(input: []const T, weights: []const T, comptime U: type) ?WeightedSummaryStats(U) {
            comptime requireFloatLane(U, "weightedSummaryStatsSliceAs");
            if (input.len == 0 or weights.len < input.len) return null;

            const Wide = Vec(U, lanes);
            const zero_t = zero();
            var count: usize = 0;
            var weight_sum_v = Wide.zero();
            var weighted_sum_v = Wide.zero();
            var weighted_sq_sum_v = Wide.zero();
            var min_value: T = undefined;
            var max_value: T = undefined;

            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const values = load(input[i..]);
                const w = load(weights[i..]);
                if (w.lt(zero_t).any()) return null;

                const active = w.gt(zero_t);
                if (active.any()) {
                    const first = values.extractRuntime(active.firstTrue().?);
                    const chunk_min = values.reduceMinWhere(active, first);
                    const chunk_max = values.reduceMaxWhere(active, first);
                    if (count == 0) {
                        min_value = chunk_min;
                        max_value = chunk_max;
                    } else {
                        min_value = @min(min_value, chunk_min);
                        max_value = @max(max_value, chunk_max);
                    }
                    count += active.count();

                    const wide_values = values.cast(U);
                    const selected_weights = active.select(U, w.cast(U), Wide.zero());
                    weight_sum_v = weight_sum_v.add(selected_weights);
                    weighted_sum_v = weighted_sum_v.add(wide_values.mul(selected_weights));
                    weighted_sq_sum_v = weighted_sq_sum_v.add(wide_values.mul(wide_values).mul(selected_weights));
                }
            }

            var weight_sum = weight_sum_v.reduceAdd();
            var weighted_sum = weighted_sum_v.reduceAdd();
            var weighted_sq_sum = weighted_sq_sum_v.reduceAdd();
            while (i < input.len) : (i += 1) {
                const weight = weights[i];
                if (weight < zeroScalar(T)) return null;
                if (weight > zeroScalar(T)) {
                    if (count == 0) {
                        min_value = input[i];
                        max_value = input[i];
                    } else {
                        min_value = @min(min_value, input[i]);
                        max_value = @max(max_value, input[i]);
                    }
                    count += 1;

                    const value_wide = castScalar(U, input[i]);
                    const weight_wide = castScalar(U, weight);
                    weight_sum += weight_wide;
                    weighted_sum += value_wide * weight_wide;
                    weighted_sq_sum += value_wide * value_wide * weight_wide;
                }
            }
            if (count == 0 or weight_sum == 0) return null;

            const mean = weighted_sum / weight_sum;
            const variance = @max(@as(U, 0), weighted_sq_sum / weight_sum - mean * mean);
            return .{
                .count = count,
                .weight_sum = weight_sum,
                .min = min_value,
                .max = max_value,
                .weighted_sum = weighted_sum,
                .mean = mean,
                .variance = variance,
                .stddev = @sqrt(variance),
            };
        }

        /// Fused weighted population summary statistics for every row in a
        /// flat row-major matrix.
        ///
        /// `input` and `weights` contain `row_count * dimension` values and
        /// `output` receives one weighted summary per row. Empty input or
        /// invalid dimensions write nothing and return 0. Returns null when
        /// output space is insufficient, weights are short, or any row has
        /// invalid/all-zero weights.
        pub inline fn weightedSummaryStatsRowsSliceAs(
            input: []const T,
            weights: []const T,
            dimension: usize,
            comptime U: type,
            output: []WeightedSummaryStats(U),
        ) ?usize {
            comptime requireFloatLane(U, "weightedSummaryStatsRowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (weights.len < input.len) return null;
            const rows = input.len / dimension;
            std.debug.assert(output.len >= rows);
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                output[row] = weightedSummaryStatsSliceAs(input[start..][0..dimension], weights[start..][0..dimension], U) orelse return null;
            }
            return rows;
        }

        pub inline fn weightedSummaryStatsRowsSliceCheckedAs(
            input: []const T,
            weights: []const T,
            dimension: usize,
            comptime U: type,
            output: []WeightedSummaryStats(U),
        ) ?usize {
            comptime requireFloatLane(U, "weightedSummaryStatsRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            const rows = input.len / dimension;
            if (weights.len < input.len or output.len < rows) return null;
            return weightedSummaryStatsRowsSliceAs(input, weights, dimension, U, output);
        }

        /// Fused weighted population summary statistics for lanes selected by
        /// a comptime predicate.
        ///
        /// This is the weighted counterpart to `summaryStatsSliceWhereAs` and
        /// the predicate-filtered counterpart to `weightedSummaryStatsSliceAs`.
        /// Predicate-false lanes are ignored entirely. Negative weights on
        /// selected lanes are invalid and return null; zero-weight selected
        /// lanes do not contribute to count/min/max or weighted statistics.
        pub inline fn weightedSummaryStatsSliceWhereAs(
            input: []const T,
            weights: []const T,
            comptime predicate: fn (T) bool,
            comptime U: type,
        ) ?WeightedSummaryStats(U) {
            comptime requireFloatLane(U, "weightedSummaryStatsSliceWhereAs");
            if (input.len == 0 or weights.len < input.len) return null;

            const Wide = Vec(U, lanes);
            const zero_t = zero();
            var count: usize = 0;
            var weight_sum_v = Wide.zero();
            var weighted_sum_v = Wide.zero();
            var weighted_sq_sum_v = Wide.zero();
            var min_value: T = undefined;
            var max_value: T = undefined;

            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const values = load(input[i..]);
                const selected = values.maskFrom(predicate);
                if (selected.any()) {
                    const w = load(weights[i..]);
                    if (w.lt(zero_t).bitAnd(selected).any()) return null;

                    const active = w.gt(zero_t).bitAnd(selected);
                    if (active.any()) {
                        const first = values.extractRuntime(active.firstTrue().?);
                        const chunk_min = values.reduceMinWhere(active, first);
                        const chunk_max = values.reduceMaxWhere(active, first);
                        if (count == 0) {
                            min_value = chunk_min;
                            max_value = chunk_max;
                        } else {
                            min_value = @min(min_value, chunk_min);
                            max_value = @max(max_value, chunk_max);
                        }
                        count += active.count();

                        const wide_values = values.cast(U);
                        const selected_weights = active.select(U, w.cast(U), Wide.zero());
                        weight_sum_v = weight_sum_v.add(selected_weights);
                        weighted_sum_v = weighted_sum_v.add(wide_values.mul(selected_weights));
                        weighted_sq_sum_v = weighted_sq_sum_v.add(wide_values.mul(wide_values).mul(selected_weights));
                    }
                }
            }

            var weight_sum = weight_sum_v.reduceAdd();
            var weighted_sum = weighted_sum_v.reduceAdd();
            var weighted_sq_sum = weighted_sq_sum_v.reduceAdd();
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    const weight = weights[i];
                    if (weight < zeroScalar(T)) return null;
                    if (weight > zeroScalar(T)) {
                        if (count == 0) {
                            min_value = input[i];
                            max_value = input[i];
                        } else {
                            min_value = @min(min_value, input[i]);
                            max_value = @max(max_value, input[i]);
                        }
                        count += 1;

                        const value_wide = castScalar(U, input[i]);
                        const weight_wide = castScalar(U, weight);
                        weight_sum += weight_wide;
                        weighted_sum += value_wide * weight_wide;
                        weighted_sq_sum += value_wide * value_wide * weight_wide;
                    }
                }
            }
            if (count == 0 or weight_sum == 0) return null;

            const mean = weighted_sum / weight_sum;
            const variance = @max(@as(U, 0), weighted_sq_sum / weight_sum - mean * mean);
            return .{
                .count = count,
                .weight_sum = weight_sum,
                .min = min_value,
                .max = max_value,
                .weighted_sum = weighted_sum,
                .mean = mean,
                .variance = variance,
                .stddev = @sqrt(variance),
            };
        }

        /// Fused population summary statistics for lanes selected by a
        /// comptime predicate.
        ///
        /// This is the Zig-style masked pipeline equivalent of filtering then
        /// calling `summaryStatsSliceAs`, but it avoids writing a temporary
        /// filtered slice and computes count/min/max/sum/variance/stddev in a
        /// single vectorized pass. Returns null when no lane matches.
        pub inline fn summaryStatsSliceWhereAs(input: []const T, comptime predicate: fn (T) bool, comptime U: type) ?SummaryStats(U) {
            comptime requireFloatLane(U, "summaryStatsSliceWhereAs");

            const Wide = Vec(U, lanes);
            var count: usize = 0;
            var sum_v = Wide.zero();
            var sum_sq_v = Wide.zero();
            var min_value: T = undefined;
            var max_value: T = undefined;

            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = v.maskFrom(predicate);
                if (mask.any()) {
                    const first = v.extractRuntime(mask.firstTrue().?);
                    min_value = if (count == 0) v.reduceMinWhere(mask, first) else @min(min_value, v.reduceMinWhere(mask, first));
                    max_value = if (count == 0) v.reduceMaxWhere(mask, first) else @max(max_value, v.reduceMaxWhere(mask, first));
                    count += mask.count();
                    const wide = v.cast(U);
                    const selected = mask.select(U, wide, Wide.zero());
                    sum_v = sum_v.add(selected);
                    sum_sq_v = sum_sq_v.add(selected.mul(selected));
                }
            }

            var sum = sum_v.reduceAdd();
            var sum_sq = sum_sq_v.reduceAdd();
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    if (count == 0) {
                        min_value = input[i];
                        max_value = input[i];
                    } else {
                        min_value = @min(min_value, input[i]);
                        max_value = @max(max_value, input[i]);
                    }
                    count += 1;
                    const value = castScalar(U, input[i]);
                    sum += value;
                    sum_sq += value * value;
                }
            }
            if (count == 0) return null;

            const n: U = @floatFromInt(count);
            const mean = sum / n;
            const variance = @max(@as(U, 0), sum_sq / n - mean * mean);
            return .{
                .count = count,
                .min = min_value,
                .max = max_value,
                .sum = sum,
                .mean = mean,
                .variance = variance,
                .stddev = @sqrt(variance),
            };
        }

        pub inline fn covarianceSliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "covarianceSliceAs");
            comptime requireFloatLane(U, "covarianceSliceAs");
            if (lhs.len == 0) return null;
            std.debug.assert(rhs.len >= lhs.len);
            const lhs_mean = meanSliceAs(lhs, U).?;
            const rhs_mean = meanSliceAs(rhs[0..lhs.len], U).?;
            var sum: U = 0;
            var correction: U = 0;
            for (lhs, rhs[0..lhs.len]) |a, b| {
                const value = (@as(U, @floatCast(a)) - lhs_mean) * (@as(U, @floatCast(b)) - rhs_mean);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(lhs.len));
        }

        pub inline fn correlationSliceAs(lhs: []const T, rhs: []const T, comptime U: type) ?U {
            const covariance = covarianceSliceAs(lhs, rhs, U) orelse return null;
            const lhs_stddev = stddevSliceAs(lhs, U).?;
            const rhs_stddev = stddevSliceAs(rhs[0..lhs.len], U).?;
            if (lhs_stddev == 0 or rhs_stddev == 0) return null;
            return covariance / (lhs_stddev * rhs_stddev);
        }

        pub fn LinearRegression(comptime U: type) type {
            comptime requireFloatLane(U, "LinearRegression");
            return struct {
                slope: U,
                intercept: U,
            };
        }

        /// Fits `y = slope * x + intercept` for two floating-point slices.
        ///
        /// Returns null for empty input, insufficient `rhs` length, or zero
        /// variance in `x`.
        pub inline fn linearRegressionSliceAs(x: []const T, y: []const T, comptime U: type) ?LinearRegression(U) {
            comptime requireFloatLane(T, "linearRegressionSliceAs");
            comptime requireFloatLane(U, "linearRegressionSliceAs");
            if (x.len == 0 or y.len < x.len) return null;
            const x_variance = varianceSliceAs(x, U).?;
            if (x_variance == 0) return null;
            const covariance = covarianceSliceAs(x, y[0..x.len], U).?;
            const slope = covariance / x_variance;
            const intercept = meanSliceAs(y[0..x.len], U).? - slope * meanSliceAs(x, U).?;
            return .{ .slope = slope, .intercept = intercept };
        }

        pub inline fn meanAbsoluteErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "meanAbsoluteErrorSliceAs");
            comptime requireFloatLane(U, "meanAbsoluteErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const value = @abs(@as(U, @floatCast(a)) - @as(U, @floatCast(e)));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        /// Mean signed prediction error, `mean(actual - expected)`.
        ///
        /// Positive values indicate over-prediction; negative values indicate
        /// under-prediction.
        pub inline fn meanBiasErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "meanBiasErrorSliceAs");
            comptime requireFloatLane(U, "meanBiasErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const value = @as(U, @floatCast(a)) - @as(U, @floatCast(e));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        pub inline fn meanSquaredErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "meanSquaredErrorSliceAs");
            comptime requireFloatLane(U, "meanSquaredErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const diff = @as(U, @floatCast(a)) - @as(U, @floatCast(e));
                const value = diff * diff;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        /// Mean absolute percentage error as a unit fraction.
        ///
        /// Returns null when any expected value is zero because the percentage
        /// denominator would be undefined.
        pub inline fn meanAbsolutePercentageErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "meanAbsolutePercentageErrorSliceAs");
            comptime requireFloatLane(U, "meanAbsolutePercentageErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const expected_wide: U = @floatCast(e);
                if (expected_wide == 0) return null;
                const value = @abs((@as(U, @floatCast(a)) - expected_wide) / expected_wide);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        /// Symmetric mean absolute percentage error as a unit fraction.
        ///
        /// Uses `2 * abs(actual - expected) / (abs(expected) + abs(actual))`.
        /// Returns null when any pair has both expected and actual equal to
        /// zero because the denominator would be undefined.
        pub inline fn symmetricMeanAbsolutePercentageErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "symmetricMeanAbsolutePercentageErrorSliceAs");
            comptime requireFloatLane(U, "symmetricMeanAbsolutePercentageErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const expected_wide: U = @floatCast(e);
                const actual_wide: U = @floatCast(a);
                const denominator = @abs(expected_wide) + @abs(actual_wide);
                if (denominator == 0) return null;
                const value = 2 * @abs(actual_wide - expected_wide) / denominator;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        pub inline fn rootMeanSquaredErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            const mse = meanSquaredErrorSliceAs(expected, actual, U) orelse return null;
            return @sqrt(mse);
        }

        pub inline fn maxAbsoluteErrorSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "maxAbsoluteErrorSliceAs");
            comptime requireFloatLane(U, "maxAbsoluteErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            var max_error: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                max_error = @max(max_error, @abs(@as(U, @floatCast(a)) - @as(U, @floatCast(e))));
            }
            return max_error;
        }

        /// Median absolute error for expected/actual values.
        ///
        /// `scratch` must have room for `expected.len` values of `U`; it is
        /// filled with absolute residuals and sorted to compute the median.
        pub inline fn medianAbsoluteErrorSliceAs(expected: []const T, actual: []const T, comptime U: type, scratch: []U) ?U {
            comptime requireFloatLane(T, "medianAbsoluteErrorSliceAs");
            comptime requireFloatLane(U, "medianAbsoluteErrorSliceAs");
            if (expected.len == 0 or actual.len < expected.len or scratch.len < expected.len) return null;
            const errors = scratch[0..expected.len];
            for (expected, actual[0..expected.len], errors) |e, a, *dest| {
                dest.* = @abs(@as(U, @floatCast(a)) - @as(U, @floatCast(e)));
            }
            const Less = struct {
                fn less(_: void, lhs: U, rhs: U) bool {
                    return lhs < rhs;
                }
            };
            std.sort.block(U, errors, {}, Less.less);
            const mid = errors.len / 2;
            if (errors.len % 2 == 1) return errors[mid];
            return (errors[mid - 1] + errors[mid]) / @as(U, 2);
        }

        /// Mean Huber loss for expected/actual values.
        ///
        /// Residuals with magnitude up to `delta` use squared loss
        /// `0.5 * residual²`; larger residuals use linear loss
        /// `delta * (abs(residual) - 0.5 * delta)`.
        pub inline fn huberLossSliceAs(expected: []const T, actual: []const T, comptime U: type, delta: U) ?U {
            comptime requireFloatLane(T, "huberLossSliceAs");
            comptime requireFloatLane(U, "huberLossSliceAs");
            if (expected.len == 0 or actual.len < expected.len or delta <= 0) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const residual = @as(U, @floatCast(a)) - @as(U, @floatCast(e));
                const abs_error = @abs(residual);
                const value = if (abs_error <= delta)
                    @as(U, 0.5) * abs_error * abs_error
                else
                    delta * (abs_error - @as(U, 0.5) * delta);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        /// Mean pinball/quantile loss for expected/actual quantile predictions.
        ///
        /// `quantile` must be in `[0, 1]`. Residuals are `expected - actual`;
        /// under-predictions are weighted by `quantile`, over-predictions by
        /// `1 - quantile`.
        pub inline fn quantileLossSliceAs(expected: []const T, actual: []const T, comptime U: type, quantile: U) ?U {
            comptime requireFloatLane(T, "quantileLossSliceAs");
            comptime requireFloatLane(U, "quantileLossSliceAs");
            if (expected.len == 0 or actual.len < expected.len or quantile < 0 or quantile > 1) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const residual = @as(U, @floatCast(e)) - @as(U, @floatCast(a));
                const value = if (residual >= 0)
                    quantile * residual
                else
                    (quantile - 1) * residual;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(expected.len));
        }

        pub fn ErrorMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "ErrorMetrics");
            return struct {
                mean_absolute_error: U,
                mean_squared_error: U,
                root_mean_squared_error: U,
                max_absolute_error: U,
                r2_score: ?U,
            };
        }

        /// Fused prediction-error summary for expected/actual values.
        ///
        /// Computes MAE, MSE, RMSE, maximum absolute error, and R²-related
        /// state in a single slice pass. Returns null for empty input or
        /// insufficient `actual` length; the `r2_score` field is null when
        /// `expected` has zero variance.
        pub inline fn errorMetricsSliceAs(expected: []const T, actual: []const T, comptime U: type) ?ErrorMetrics(U) {
            comptime requireFloatLane(T, "errorMetricsSliceAs");
            comptime requireFloatLane(U, "errorMetricsSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;

            var n: U = 0;
            var expected_mean: U = 0;
            var sst: U = 0;
            var sum_abs: U = 0;
            var sum_abs_correction: U = 0;
            var sum_sq: U = 0;
            var sum_sq_correction: U = 0;
            var max_abs: U = 0;

            for (expected, actual[0..expected.len]) |e, a| {
                const e_wide: U = @floatCast(e);
                const residual = @as(U, @floatCast(a)) - e_wide;
                const abs_error = @abs(residual);
                const squared_error = residual * residual;
                max_abs = @max(max_abs, abs_error);

                const next_abs = sum_abs + abs_error;
                if (@abs(sum_abs) >= @abs(abs_error)) {
                    sum_abs_correction += (sum_abs - next_abs) + abs_error;
                } else {
                    sum_abs_correction += (abs_error - next_abs) + sum_abs;
                }
                sum_abs = next_abs;

                const next_sq = sum_sq + squared_error;
                if (@abs(sum_sq) >= @abs(squared_error)) {
                    sum_sq_correction += (sum_sq - next_sq) + squared_error;
                } else {
                    sum_sq_correction += (squared_error - next_sq) + sum_sq;
                }
                sum_sq = next_sq;

                n += 1;
                const delta = e_wide - expected_mean;
                expected_mean += delta / n;
                const centered = e_wide - expected_mean;
                sst += delta * centered;
            }

            const total_abs = sum_abs + sum_abs_correction;
            const total_sq = sum_sq + sum_sq_correction;
            const mse = total_sq / n;
            const r2_score: ?U = if (sst == 0) null else 1 - total_sq / sst;
            return .{
                .mean_absolute_error = total_abs / n,
                .mean_squared_error = mse,
                .root_mean_squared_error = @sqrt(mse),
                .max_absolute_error = max_abs,
                .r2_score = r2_score,
            };
        }

        pub const BinaryClassificationCounts = struct {
            true_positive: usize,
            false_positive: usize,
            true_negative: usize,
            false_negative: usize,

            pub inline fn total(self: @This()) usize {
                return self.true_positive + self.false_positive + self.true_negative + self.false_negative;
            }
        };

        pub fn BinaryClassificationMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryClassificationMetrics");
            return struct {
                counts: BinaryClassificationCounts,
                accuracy: U,
                precision: ?U,
                recall: ?U,
                specificity: ?U,
                f1_score: ?U,
                balanced_accuracy: ?U,
                matthews_correlation: ?U,
            };
        }

        pub fn WeightedBinaryClassificationCounts(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryClassificationCounts");
            return struct {
                true_positive: U,
                false_positive: U,
                true_negative: U,
                false_negative: U,

                pub inline fn total(self: @This()) U {
                    return self.true_positive + self.false_positive + self.true_negative + self.false_negative;
                }
            };
        }

        pub fn WeightedBinaryClassificationMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryClassificationMetrics");
            return struct {
                counts: WeightedBinaryClassificationCounts(U),
                accuracy: U,
                precision: ?U,
                recall: ?U,
                specificity: ?U,
                f1_score: ?U,
                balanced_accuracy: ?U,
                matthews_correlation: ?U,
            };
        }

        pub fn BinaryThresholdSelection(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryThresholdSelection");
            return struct {
                threshold: T,
                metrics: BinaryClassificationMetrics(U),
            };
        }

        pub fn WeightedBinaryThresholdSelection(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryThresholdSelection");
            return struct {
                threshold: T,
                metrics: WeightedBinaryClassificationMetrics(U),
            };
        }

        pub fn BinaryPrecisionRecallPoint(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryPrecisionRecallPoint");
            return struct {
                threshold: T,
                true_positive: usize,
                false_positive: usize,
                precision: U,
                recall: U,
            };
        }

        pub fn WeightedBinaryPrecisionRecallPoint(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryPrecisionRecallPoint");
            return struct {
                threshold: T,
                true_positive: U,
                false_positive: U,
                precision: U,
                recall: U,
            };
        }

        pub fn BinaryRocPoint(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryRocPoint");
            return struct {
                threshold: T,
                true_positive: usize,
                false_positive: usize,
                true_positive_rate: U,
                false_positive_rate: U,
            };
        }

        pub fn WeightedBinaryRocPoint(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryRocPoint");
            return struct {
                threshold: T,
                true_positive: U,
                false_positive: U,
                true_positive_rate: U,
                false_positive_rate: U,
            };
        }

        pub fn BinaryGainLiftPoint(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryGainLiftPoint");
            return struct {
                threshold: T,
                selected_count: usize,
                true_positive: usize,
                selection_rate: U,
                cumulative_gain: U,
                lift: U,
            };
        }

        pub fn WeightedBinaryGainLiftPoint(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryGainLiftPoint");
            return struct {
                threshold: T,
                selected_weight: U,
                true_positive: U,
                selection_rate: U,
                cumulative_gain: U,
                lift: U,
            };
        }

        pub fn BinaryKolmogorovSmirnov(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryKolmogorovSmirnov");
            return struct {
                statistic: U,
                threshold: T,
                true_positive_rate: U,
                false_positive_rate: U,
            };
        }

        pub fn BinaryReliabilityPoint(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryReliabilityPoint");
            return struct {
                bin_index: usize,
                lower_bound: U,
                upper_bound: U,
                sample_count: usize,
                average_confidence: U,
                observed_positive_rate: U,
                calibration_error: U,
            };
        }

        pub fn WeightedBinaryReliabilityPoint(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryReliabilityPoint");
            return struct {
                bin_index: usize,
                lower_bound: U,
                upper_bound: U,
                weight_sum: U,
                average_confidence: U,
                observed_positive_rate: U,
                calibration_error: U,
            };
        }

        pub fn BinaryCalibrationSummary(comptime U: type) type {
            comptime requireFloatLane(U, "BinaryCalibrationSummary");
            return struct {
                expected_calibration_error: U,
                maximum_calibration_error: U,
                brier_score: U,
                average_confidence: U,
                positive_rate: U,
                row_count: usize,
                populated_bin_count: usize,
            };
        }

        pub fn WeightedBinaryCalibrationSummary(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedBinaryCalibrationSummary");
            return struct {
                expected_calibration_error: U,
                maximum_calibration_error: U,
                brier_score: U,
                average_confidence: U,
                positive_rate: U,
                weight_sum: U,
                row_count: usize,
                populated_bin_count: usize,
            };
        }

        pub inline fn binaryClassificationMetricsFromCountsAs(counts: BinaryClassificationCounts, comptime U: type) ?BinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "binaryClassificationMetricsFromCountsAs");
            if (counts.total() == 0) return null;
            const total: U = @floatFromInt(counts.total());
            const tp: U = @floatFromInt(counts.true_positive);
            const fp: U = @floatFromInt(counts.false_positive);
            const tn: U = @floatFromInt(counts.true_negative);
            const fn_count: U = @floatFromInt(counts.false_negative);

            const precision_den = tp + fp;
            const recall_den = tp + fn_count;
            const specificity_den = tn + fp;
            const precision: ?U = if (precision_den == 0) null else tp / precision_den;
            const recall: ?U = if (recall_den == 0) null else tp / recall_den;
            const specificity: ?U = if (specificity_den == 0) null else tn / specificity_den;
            const f1_score: ?U = if (precision) |p|
                if (recall) |r|
                    if (p + r == 0) null else (2 * p * r) / (p + r)
                else
                    null
            else
                null;
            const balanced_accuracy: ?U = if (recall) |sensitivity|
                if (specificity) |specificity_value|
                    (sensitivity + specificity_value) / 2
                else
                    null
            else
                null;
            const matthews_den = (tp + fp) * (tp + fn_count) * (tn + fp) * (tn + fn_count);
            const matthews_correlation: ?U = if (matthews_den == 0)
                null
            else
                (tp * tn - fp * fn_count) / @sqrt(matthews_den);

            return .{
                .counts = counts,
                .accuracy = (tp + tn) / total,
                .precision = precision,
                .recall = recall,
                .specificity = specificity,
                .f1_score = f1_score,
                .balanced_accuracy = balanced_accuracy,
                .matthews_correlation = matthews_correlation,
            };
        }

        pub inline fn weightedBinaryClassificationMetricsFromCountsAs(
            comptime U: type,
            counts: WeightedBinaryClassificationCounts(U),
        ) ?WeightedBinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "weightedBinaryClassificationMetricsFromCountsAs");
            const total = counts.total();
            if (total == 0) return null;
            const tp = counts.true_positive;
            const fp = counts.false_positive;
            const tn = counts.true_negative;
            const fn_count = counts.false_negative;

            const precision_den = tp + fp;
            const recall_den = tp + fn_count;
            const specificity_den = tn + fp;
            const precision: ?U = if (precision_den == 0) null else tp / precision_den;
            const recall: ?U = if (recall_den == 0) null else tp / recall_den;
            const specificity: ?U = if (specificity_den == 0) null else tn / specificity_den;
            const f1_score: ?U = if (precision) |p|
                if (recall) |r|
                    if (p + r == 0) null else (2 * p * r) / (p + r)
                else
                    null
            else
                null;
            const balanced_accuracy: ?U = if (recall) |sensitivity|
                if (specificity) |specificity_value|
                    (sensitivity + specificity_value) / 2
                else
                    null
            else
                null;
            const matthews_den = (tp + fp) * (tp + fn_count) * (tn + fp) * (tn + fn_count);
            const matthews_correlation: ?U = if (matthews_den == 0)
                null
            else
                (tp * tn - fp * fn_count) / @sqrt(matthews_den);

            return .{
                .counts = counts,
                .accuracy = (tp + tn) / total,
                .precision = precision,
                .recall = recall,
                .specificity = specificity,
                .f1_score = f1_score,
                .balanced_accuracy = balanced_accuracy,
                .matthews_correlation = matthews_correlation,
            };
        }

        /// Fused binary classification confusion-count pass.
        ///
        /// `positive` names the positive label; every other label is treated as
        /// negative. Returns null for empty input or insufficient `predicted`
        /// length. This intentionally exposes a high-level, Zig-friendly data
        /// pipeline instead of a Highway-style primitive-only sequence.
        pub inline fn binaryClassificationCountsSlice(expected: []const T, predicted: []const T, positive: T) ?BinaryClassificationCounts {
            if (expected.len == 0 or predicted.len < expected.len) return null;
            var counts: BinaryClassificationCounts = .{
                .true_positive = 0,
                .false_positive = 0,
                .true_negative = 0,
                .false_negative = 0,
            };

            const positive_v = splat(positive);
            var i: usize = 0;
            while (i + lanes <= expected.len) : (i += lanes) {
                const expected_positive = load(expected[i..]).eq(positive_v);
                const predicted_positive = load(predicted[i..]).eq(positive_v);
                const expected_negative = expected_positive.not();
                const predicted_negative = predicted_positive.not();
                counts.true_positive += @as(usize, @intCast(expected_positive.bitAnd(predicted_positive).count()));
                counts.false_positive += @as(usize, @intCast(expected_negative.bitAnd(predicted_positive).count()));
                counts.true_negative += @as(usize, @intCast(expected_negative.bitAnd(predicted_negative).count()));
                counts.false_negative += @as(usize, @intCast(expected_positive.bitAnd(predicted_negative).count()));
            }
            while (i < expected.len) : (i += 1) {
                const expected_positive = expected[i] == positive;
                const predicted_positive = predicted[i] == positive;
                if (expected_positive) {
                    if (predicted_positive) {
                        counts.true_positive += 1;
                    } else {
                        counts.false_negative += 1;
                    }
                } else if (predicted_positive) {
                    counts.false_positive += 1;
                } else {
                    counts.true_negative += 1;
                }
            }
            return counts;
        }

        /// Sample-weighted binary classification confusion-count pass.
        ///
        /// `positive` names the positive label; every other label is treated as
        /// negative. `weights` contains one non-negative sample weight per
        /// label; zero-weight labels do not contribute.
        pub inline fn weightedBinaryClassificationCountsSliceAs(
            expected: []const T,
            predicted: []const T,
            positive: T,
            comptime U: type,
            weights: []const U,
        ) ?WeightedBinaryClassificationCounts(U) {
            comptime requireFloatLane(U, "weightedBinaryClassificationCountsSliceAs");
            if (expected.len == 0 or predicted.len < expected.len or weights.len < expected.len) return null;
            var counts: WeightedBinaryClassificationCounts(U) = .{
                .true_positive = 0,
                .false_positive = 0,
                .true_negative = 0,
                .false_negative = 0,
            };
            var total_weight: U = 0;
            for (expected, predicted[0..expected.len], weights[0..expected.len]) |expected_label, predicted_label, weight| {
                if (weight < 0) return null;
                if (weight == 0) continue;
                total_weight += weight;
                const expected_positive = expected_label == positive;
                const predicted_positive = predicted_label == positive;
                if (expected_positive) {
                    if (predicted_positive) {
                        counts.true_positive += weight;
                    } else {
                        counts.false_negative += weight;
                    }
                } else if (predicted_positive) {
                    counts.false_positive += weight;
                } else {
                    counts.true_negative += weight;
                }
            }
            if (total_weight == 0) return null;
            return counts;
        }

        /// Sample-weighted binary classification metrics from label slices.
        pub inline fn weightedBinaryClassificationMetricsSliceAs(
            expected: []const T,
            predicted: []const T,
            positive: T,
            comptime U: type,
            weights: []const U,
        ) ?WeightedBinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "weightedBinaryClassificationMetricsSliceAs");
            const counts = weightedBinaryClassificationCountsSliceAs(expected, predicted, positive, U, weights) orelse return null;
            return weightedBinaryClassificationMetricsFromCountsAs(U, counts);
        }

        /// Binary classification accuracy/precision/recall/specificity/F1 in
        /// one public helper, backed by the fused confusion-count pass.
        ///
        /// Ratio fields that would divide by zero are null.
        pub inline fn binaryClassificationMetricsSliceAs(expected: []const T, predicted: []const T, positive: T, comptime U: type) ?BinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "binaryClassificationMetricsSliceAs");
            const counts = binaryClassificationCountsSlice(expected, predicted, positive) orelse return null;
            return binaryClassificationMetricsFromCountsAs(counts, U);
        }

        /// Micro-averaged multilabel confusion counts from row-major scores.
        ///
        /// Scores greater than or equal to `threshold` are predicted positive.
        /// `scores` and `expected_positive` contain `row_count * label_count`
        /// flattened row-major values.
        pub inline fn multilabelMicroCountsFromScoreThresholdRowsSlice(scores: []const T, expected_positive: []const bool, label_count: usize, threshold: T) ?BinaryClassificationCounts {
            comptime requireFloatLane(T, "multilabelMicroCountsFromScoreThresholdRowsSlice");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0) return null;
            return binaryClassificationCountsFromScoreThresholdSlice(scores, expected_positive, threshold);
        }

        /// Micro-averaged multilabel metrics from row-major scores and threshold.
        pub inline fn multilabelMicroMetricsFromScoreThresholdRowsSliceAs(scores: []const T, expected_positive: []const bool, label_count: usize, threshold: T, comptime U: type) ?BinaryClassificationMetrics(U) {
            comptime requireFloatLane(T, "multilabelMicroMetricsFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "multilabelMicroMetricsFromScoreThresholdRowsSliceAs");
            const counts = multilabelMicroCountsFromScoreThresholdRowsSlice(scores, expected_positive, label_count, threshold) orelse return null;
            return binaryClassificationMetricsFromCountsAs(counts, U);
        }

        /// Sample-weighted micro-averaged multilabel confusion counts from row-major scores.
        ///
        /// Scores greater than or equal to `threshold` are predicted positive.
        /// `row_weights` contains one non-negative sample weight per row;
        /// zero-weight rows do not contribute. Counts pool weighted label
        /// positions across all rows.
        pub inline fn weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            row_weights: []const T,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?WeightedBinaryClassificationCounts(U) {
            comptime requireFloatLane(T, "weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;
            if (row_weights.len < row_count) return null;

            var counts: WeightedBinaryClassificationCounts(U) = .{
                .true_positive = 0,
                .false_positive = 0,
                .true_negative = 0,
                .false_negative = 0,
            };
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                total_weight += weight_wide;
                const offset = row * label_count;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = offset + label_index;
                    const expected = expected_positive[index];
                    const predicted = scores[index] >= threshold;
                    if (expected) {
                        if (predicted) {
                            counts.true_positive += weight_wide;
                        } else {
                            counts.false_negative += weight_wide;
                        }
                    } else if (predicted) {
                        counts.false_positive += weight_wide;
                    } else {
                        counts.true_negative += weight_wide;
                    }
                }
            }
            if (total_weight == 0) return null;
            return counts;
        }

        /// Sample-weighted micro-averaged multilabel metrics from row-major scores and threshold.
        pub inline fn weightedMultilabelMicroMetricsFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            row_weights: []const T,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?WeightedBinaryClassificationMetrics(U) {
            comptime requireFloatLane(T, "weightedMultilabelMicroMetricsFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelMicroMetricsFromScoreThresholdRowsSliceAs");
            const counts = weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(scores, expected_positive, row_weights, label_count, threshold, U) orelse return null;
            return weightedBinaryClassificationMetricsFromCountsAs(U, counts);
        }

        /// Macro and support-weighted multilabel precision/recall/F1 by label
        /// directly from row-major scores and a decision threshold.
        ///
        /// Each label column is treated as a one-vs-rest binary problem.
        /// Scores greater than or equal to `threshold` are predicted positive,
        /// so callers do not need to materialize an intermediate predicted-label
        /// matrix before computing macro metrics.
        pub inline fn multilabelMacroMetricsFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?MultilabelMacroMetrics(U) {
            comptime requireFloatLane(T, "multilabelMacroMetricsFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "multilabelMacroMetricsFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;

            var precision_sum: U = 0;
            var precision_count: usize = 0;
            var recall_sum: U = 0;
            var recall_count: usize = 0;
            var f1_sum: U = 0;
            var f1_count: usize = 0;
            var weighted_precision_sum: U = 0;
            var weighted_precision_support: usize = 0;
            var weighted_recall_sum: U = 0;
            var weighted_recall_support: usize = 0;
            var weighted_f1_sum: U = 0;
            var weighted_f1_support: usize = 0;
            var valid_label_count: usize = 0;

            var label_index: usize = 0;
            while (label_index < label_count) : (label_index += 1) {
                var true_positive_count: usize = 0;
                var false_positive_count: usize = 0;
                var false_negative_count: usize = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    const index = row * label_count + label_index;
                    const expected = expected_positive[index];
                    const predicted = scores[index] >= threshold;
                    if (expected and predicted) {
                        true_positive_count += 1;
                    } else if (!expected and predicted) {
                        false_positive_count += 1;
                    } else if (expected and !predicted) {
                        false_negative_count += 1;
                    }
                }

                const expected_support = true_positive_count + false_negative_count;
                if (expected_support > 0) valid_label_count += 1;
                const support: U = @floatFromInt(expected_support);
                const precision_den = true_positive_count + false_positive_count;
                const recall_den = expected_support;
                const precision: ?U = if (precision_den == 0) null else @as(U, @floatFromInt(true_positive_count)) / @as(U, @floatFromInt(precision_den));
                const recall: ?U = if (recall_den == 0) null else @as(U, @floatFromInt(true_positive_count)) / @as(U, @floatFromInt(recall_den));

                if (precision) |precision_value| {
                    precision_sum += precision_value;
                    precision_count += 1;
                    if (expected_support > 0) {
                        weighted_precision_sum += precision_value * support;
                        weighted_precision_support += expected_support;
                    }
                    if (recall) |recall_value| {
                        if (precision_value + recall_value != 0) {
                            const f1_value = (2 * precision_value * recall_value) / (precision_value + recall_value);
                            f1_sum += f1_value;
                            f1_count += 1;
                            if (expected_support > 0) {
                                weighted_f1_sum += f1_value * support;
                                weighted_f1_support += expected_support;
                            }
                        }
                    }
                }
                if (recall) |recall_value| {
                    recall_sum += recall_value;
                    recall_count += 1;
                    if (expected_support > 0) {
                        weighted_recall_sum += recall_value * support;
                        weighted_recall_support += expected_support;
                    }
                }
            }

            if (valid_label_count == 0) return null;
            return .{
                .macro_precision = if (precision_count == 0) null else precision_sum / @as(U, @floatFromInt(precision_count)),
                .macro_recall = if (recall_count == 0) null else recall_sum / @as(U, @floatFromInt(recall_count)),
                .macro_f1_score = if (f1_count == 0) null else f1_sum / @as(U, @floatFromInt(f1_count)),
                .weighted_precision = if (weighted_precision_support == 0) null else weighted_precision_sum / @as(U, @floatFromInt(weighted_precision_support)),
                .weighted_recall = if (weighted_recall_support == 0) null else weighted_recall_sum / @as(U, @floatFromInt(weighted_recall_support)),
                .weighted_f1_score = if (weighted_f1_support == 0) null else weighted_f1_sum / @as(U, @floatFromInt(weighted_f1_support)),
                .valid_label_count = valid_label_count,
                .weighted_support = weighted_recall_support,
            };
        }

        /// Sample-weighted macro and support-weighted multilabel
        /// precision/recall/F1 by label directly from row-major scores and a
        /// decision threshold.
        pub inline fn weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            row_weights: []const T,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?WeightedMultilabelMacroMetrics(U) {
            comptime requireFloatLane(T, "weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;
            if (row_weights.len < row_count) return null;

            var total_weight: U = 0;
            for (row_weights[0..row_count]) |weight| {
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                total_weight += weight_wide;
            }
            if (total_weight == 0) return null;

            var precision_sum: U = 0;
            var precision_count: usize = 0;
            var recall_sum: U = 0;
            var recall_count: usize = 0;
            var f1_sum: U = 0;
            var f1_count: usize = 0;
            var weighted_precision_sum: U = 0;
            var weighted_precision_support: U = 0;
            var weighted_recall_sum: U = 0;
            var weighted_recall_support: U = 0;
            var weighted_f1_sum: U = 0;
            var weighted_f1_support: U = 0;
            var valid_label_count: usize = 0;

            var label_index: usize = 0;
            while (label_index < label_count) : (label_index += 1) {
                var true_positive_weight: U = 0;
                var false_positive_weight: U = 0;
                var false_negative_weight: U = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    const weight_wide: U = @floatCast(row_weights[row]);
                    if (weight_wide == 0) continue;
                    const index = row * label_count + label_index;
                    const expected = expected_positive[index];
                    const predicted = scores[index] >= threshold;
                    if (expected and predicted) {
                        true_positive_weight += weight_wide;
                    } else if (!expected and predicted) {
                        false_positive_weight += weight_wide;
                    } else if (expected and !predicted) {
                        false_negative_weight += weight_wide;
                    }
                }

                const expected_support = true_positive_weight + false_negative_weight;
                if (expected_support > 0) valid_label_count += 1;
                const precision_den = true_positive_weight + false_positive_weight;
                const recall_den = expected_support;
                const precision: ?U = if (precision_den == 0) null else true_positive_weight / precision_den;
                const recall: ?U = if (recall_den == 0) null else true_positive_weight / recall_den;

                if (precision) |precision_value| {
                    precision_sum += precision_value;
                    precision_count += 1;
                    if (expected_support > 0) {
                        weighted_precision_sum += precision_value * expected_support;
                        weighted_precision_support += expected_support;
                    }
                    if (recall) |recall_value| {
                        if (precision_value + recall_value != 0) {
                            const f1_value = (2 * precision_value * recall_value) / (precision_value + recall_value);
                            f1_sum += f1_value;
                            f1_count += 1;
                            if (expected_support > 0) {
                                weighted_f1_sum += f1_value * expected_support;
                                weighted_f1_support += expected_support;
                            }
                        }
                    }
                }
                if (recall) |recall_value| {
                    recall_sum += recall_value;
                    recall_count += 1;
                    if (expected_support > 0) {
                        weighted_recall_sum += recall_value * expected_support;
                        weighted_recall_support += expected_support;
                    }
                }
            }

            if (valid_label_count == 0) return null;
            return .{
                .macro_precision = if (precision_count == 0) null else precision_sum / @as(U, @floatFromInt(precision_count)),
                .macro_recall = if (recall_count == 0) null else recall_sum / @as(U, @floatFromInt(recall_count)),
                .macro_f1_score = if (f1_count == 0) null else f1_sum / @as(U, @floatFromInt(f1_count)),
                .weighted_precision = if (weighted_precision_support == 0) null else weighted_precision_sum / weighted_precision_support,
                .weighted_recall = if (weighted_recall_support == 0) null else weighted_recall_sum / weighted_recall_support,
                .weighted_f1_score = if (weighted_f1_support == 0) null else weighted_f1_sum / weighted_f1_support,
                .valid_label_count = valid_label_count,
                .weighted_support = weighted_recall_support,
            };
        }

        /// Multilabel Hamming loss directly from row-major scores and a decision threshold.
        ///
        /// Scores greater than or equal to `threshold` are predicted positive,
        /// so callers can evaluate set disagreement without materializing an
        /// intermediate predicted-label matrix.
        pub inline fn multilabelHammingLossFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "multilabelHammingLossFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "multilabelHammingLossFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;

            var mismatches: usize = 0;
            for (scores, expected_positive[0..scores.len]) |score, expected| {
                mismatches += @intFromBool((score >= threshold) != expected);
            }
            return @as(U, @floatFromInt(mismatches)) / @as(U, @floatFromInt(scores.len));
        }

        /// Sample-weighted multilabel Hamming loss directly from row-major scores.
        pub inline fn weightedMultilabelHammingLossFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            row_weights: []const T,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "weightedMultilabelHammingLossFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelHammingLossFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;
            if (row_weights.len < row_count) return null;

            var weighted_mismatches: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                total_weight += weight_wide;
                const offset = row * label_count;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = offset + label_index;
                    if ((scores[index] >= threshold) != expected_positive[index]) {
                        weighted_mismatches += weight_wide;
                    }
                }
            }
            if (total_weight == 0) return null;
            return weighted_mismatches / (total_weight * @as(U, @floatFromInt(label_count)));
        }

        /// Multilabel subset accuracy directly from row-major scores and a threshold.
        ///
        /// A row is correct only when all thresholded predictions match the
        /// expected boolean labels.
        pub inline fn multilabelSubsetAccuracyFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "multilabelSubsetAccuracyFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "multilabelSubsetAccuracyFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;

            var exact_matches: usize = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                var row_matches = true;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    if ((scores[index] >= threshold) != expected_positive[index]) {
                        row_matches = false;
                        break;
                    }
                }
                exact_matches += @intFromBool(row_matches);
            }
            return @as(U, @floatFromInt(exact_matches)) / @as(U, @floatFromInt(row_count));
        }

        /// Sample-weighted multilabel subset accuracy directly from row-major scores.
        pub inline fn weightedMultilabelSubsetAccuracyFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            row_weights: []const T,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "weightedMultilabelSubsetAccuracyFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelSubsetAccuracyFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;
            if (row_weights.len < row_count) return null;

            var exact_weight: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                total_weight += weight_wide;
                var row_matches = true;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    if ((scores[index] >= threshold) != expected_positive[index]) {
                        row_matches = false;
                        break;
                    }
                }
                if (row_matches) exact_weight += weight_wide;
            }
            if (total_weight == 0) return null;
            return exact_weight / total_weight;
        }

        /// Multilabel Jaccard/IoU directly from row-major scores and a threshold.
        pub inline fn multilabelJaccardFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?MultilabelJaccard(U) {
            comptime requireFloatLane(T, "multilabelJaccardFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "multilabelJaccardFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;

            var sample_sum: U = 0;
            var valid_row_count: usize = 0;
            var micro_intersection_count: usize = 0;
            var micro_union_count: usize = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                var row_intersection_count: usize = 0;
                var row_union_count: usize = 0;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    const expected = expected_positive[index];
                    const predicted = scores[index] >= threshold;
                    if (expected and predicted) row_intersection_count += 1;
                    if (expected or predicted) row_union_count += 1;
                }
                micro_intersection_count += row_intersection_count;
                micro_union_count += row_union_count;
                if (row_union_count > 0) {
                    sample_sum += @as(U, @floatFromInt(row_intersection_count)) / @as(U, @floatFromInt(row_union_count));
                    valid_row_count += 1;
                }
            }

            if (valid_row_count == 0 or micro_union_count == 0) return null;
            return .{
                .sample_average_jaccard = sample_sum / @as(U, @floatFromInt(valid_row_count)),
                .micro_jaccard = @as(U, @floatFromInt(micro_intersection_count)) / @as(U, @floatFromInt(micro_union_count)),
                .valid_row_count = valid_row_count,
                .micro_union_count = micro_union_count,
            };
        }

        /// Sample-weighted multilabel Jaccard/IoU directly from row-major scores.
        pub inline fn weightedMultilabelJaccardFromScoreThresholdRowsSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            row_weights: []const T,
            label_count: usize,
            threshold: T,
            comptime U: type,
        ) ?WeightedMultilabelJaccard(U) {
            comptime requireFloatLane(T, "weightedMultilabelJaccardFromScoreThresholdRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelJaccardFromScoreThresholdRowsSliceAs");
            if (label_count == 0 or scores.len == 0 or scores.len % label_count != 0 or expected_positive.len < scores.len) return null;
            const row_count = scores.len / label_count;
            if (row_weights.len < row_count) return null;

            var sample_sum: U = 0;
            var valid_row_weight: U = 0;
            var micro_intersection_weight: U = 0;
            var micro_union_weight: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                total_weight += weight_wide;
                var row_intersection_count: usize = 0;
                var row_union_count: usize = 0;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    const expected = expected_positive[index];
                    const predicted = scores[index] >= threshold;
                    if (expected and predicted) row_intersection_count += 1;
                    if (expected or predicted) row_union_count += 1;
                }
                micro_intersection_weight += weight_wide * @as(U, @floatFromInt(row_intersection_count));
                micro_union_weight += weight_wide * @as(U, @floatFromInt(row_union_count));
                if (row_union_count > 0) {
                    sample_sum += weight_wide * @as(U, @floatFromInt(row_intersection_count)) / @as(U, @floatFromInt(row_union_count));
                    valid_row_weight += weight_wide;
                }
            }

            if (total_weight == 0 or valid_row_weight == 0 or micro_union_weight == 0) return null;
            return .{
                .sample_average_jaccard = sample_sum / valid_row_weight,
                .micro_jaccard = micro_intersection_weight / micro_union_weight,
                .valid_row_weight = valid_row_weight,
                .micro_union_weight = micro_union_weight,
            };
        }

        /// Multilabel Brier score for row-major probabilities and boolean labels.
        ///
        /// `probabilities` and `expected_positive` contain
        /// `row_count * label_count` values. Probabilities must be in `[0, 1]`.
        pub inline fn multilabelBrierScoreRowsSliceAs(probabilities: []const T, expected_positive: []const bool, label_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(T, "multilabelBrierScoreRowsSliceAs");
            comptime requireFloatLane(U, "multilabelBrierScoreRowsSliceAs");
            if (label_count == 0 or probabilities.len == 0 or probabilities.len % label_count != 0 or expected_positive.len < probabilities.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (probabilities, expected_positive[0..probabilities.len]) |probability, expected| {
                if (probability < 0 or probability > 1) return null;
                const target: U = if (expected) 1 else 0;
                const diff = @as(U, @floatCast(probability)) - target;
                const value = diff * diff;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(probabilities.len));
        }

        /// Sample-weighted multilabel Brier score for row-major probabilities.
        ///
        /// `row_weights` contains one sample weight per row. Negative weights
        /// are rejected, zero-weight rows do not contribute, and the result is
        /// the weighted mean across row-major label positions.
        pub inline fn weightedMultilabelBrierScoreRowsSliceAs(probabilities: []const T, expected_positive: []const bool, row_weights: []const T, label_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(T, "weightedMultilabelBrierScoreRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelBrierScoreRowsSliceAs");
            if (label_count == 0 or probabilities.len == 0 or probabilities.len % label_count != 0 or expected_positive.len < probabilities.len) return null;
            const row_count = probabilities.len / label_count;
            if (row_weights.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                weight_sum += weight_wide;
                const offset = row * label_count;
                for (probabilities[offset..][0..label_count], expected_positive[offset..][0..label_count]) |probability, expected| {
                    if (probability < 0 or probability > 1) return null;
                    const target: U = if (expected) 1 else 0;
                    const diff = @as(U, @floatCast(probability)) - target;
                    const value = diff * diff * weight_wide;
                    const next = sum + value;
                    if (@abs(sum) >= @abs(value)) {
                        correction += (sum - next) + value;
                    } else {
                        correction += (value - next) + sum;
                    }
                    sum = next;
                }
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / (weight_sum * @as(U, @floatFromInt(label_count)));
        }

        /// Multilabel binary cross-entropy/log-loss for row-major probabilities.
        ///
        /// Probabilities must be in `[0, 1]` and are clipped to
        /// `[epsilon, 1 - epsilon]` before taking logs. Expected labels are
        /// boolean indicators with the same flattened row-major shape.
        pub inline fn multilabelLogLossRowsSliceAs(probabilities: []const T, expected_positive: []const bool, label_count: usize, comptime U: type, epsilon: U) ?U {
            comptime requireFloatLane(T, "multilabelLogLossRowsSliceAs");
            comptime requireFloatLane(U, "multilabelLogLossRowsSliceAs");
            if (label_count == 0 or probabilities.len == 0 or probabilities.len % label_count != 0 or expected_positive.len < probabilities.len) return null;
            if (epsilon < 0 or epsilon >= 0.5) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (probabilities, expected_positive[0..probabilities.len]) |probability, expected| {
                if (probability < 0 or probability > 1) return null;
                const p = @min(@max(@as(U, @floatCast(probability)), epsilon), 1 - epsilon);
                const value = if (expected) -@log(p) else -@log(1 - p);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(probabilities.len));
        }

        /// Sample-weighted multilabel binary cross-entropy/log-loss for row-major probabilities.
        ///
        /// Probabilities must be in `[0, 1]` and are clipped to
        /// `[epsilon, 1 - epsilon]` before taking logs. `row_weights` contains
        /// one sample weight per row; negative weights are rejected and
        /// zero-weight rows do not contribute.
        pub inline fn weightedMultilabelLogLossRowsSliceAs(probabilities: []const T, expected_positive: []const bool, row_weights: []const T, label_count: usize, comptime U: type, epsilon: U) ?U {
            comptime requireFloatLane(T, "weightedMultilabelLogLossRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelLogLossRowsSliceAs");
            if (label_count == 0 or probabilities.len == 0 or probabilities.len % label_count != 0 or expected_positive.len < probabilities.len) return null;
            if (epsilon < 0 or epsilon >= 0.5) return null;
            const row_count = probabilities.len / label_count;
            if (row_weights.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                weight_sum += weight_wide;
                const offset = row * label_count;
                for (probabilities[offset..][0..label_count], expected_positive[offset..][0..label_count]) |probability, expected| {
                    if (probability < 0 or probability > 1) return null;
                    const p = @min(@max(@as(U, @floatCast(probability)), epsilon), 1 - epsilon);
                    const value = (if (expected) -@log(p) else -@log(1 - p)) * weight_wide;
                    const next = sum + value;
                    if (@abs(sum) >= @abs(value)) {
                        correction += (sum - next) + value;
                    } else {
                        correction += (value - next) + sum;
                    }
                    sum = next;
                }
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / (weight_sum * @as(U, @floatFromInt(label_count)));
        }

        /// Multilabel binary cross-entropy/log-loss directly from logits.
        ///
        /// Uses the stable binary logits loss identity for each flattened
        /// row-major label position and returns the mean loss across all
        /// positions. This avoids materializing sigmoid probabilities.
        pub inline fn multilabelLogLossWithLogitsRowsSliceAs(logits: []const T, expected_positive: []const bool, label_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(T, "multilabelLogLossWithLogitsRowsSliceAs");
            comptime requireFloatLane(U, "multilabelLogLossWithLogitsRowsSliceAs");
            if (label_count == 0 or logits.len == 0 or logits.len % label_count != 0 or expected_positive.len < logits.len) return null;

            var sum: U = 0;
            var correction: U = 0;
            for (logits, expected_positive[0..logits.len]) |logit, expected| {
                const x: U = @floatCast(logit);
                const target: U = if (expected) 1 else 0;
                const value = @max(x, 0) - target * x + @log(1 + @exp(-@abs(x)));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(logits.len));
        }

        /// Sample-weighted multilabel binary cross-entropy/log-loss from logits.
        ///
        /// `row_weights` contains one sample weight per row. Negative weights
        /// are rejected, zero-weight rows do not contribute, and the result is
        /// the weighted mean across row-major label positions.
        pub inline fn weightedMultilabelLogLossWithLogitsRowsSliceAs(logits: []const T, expected_positive: []const bool, row_weights: []const T, label_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(T, "weightedMultilabelLogLossWithLogitsRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelLogLossWithLogitsRowsSliceAs");
            if (label_count == 0 or logits.len == 0 or logits.len % label_count != 0 or expected_positive.len < logits.len) return null;
            const row_count = logits.len / label_count;
            if (row_weights.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                weight_sum += weight_wide;
                const offset = row * label_count;
                for (logits[offset..][0..label_count], expected_positive[offset..][0..label_count]) |logit, expected| {
                    const x: U = @floatCast(logit);
                    const target: U = if (expected) 1 else 0;
                    const value = (@max(x, 0) - target * x + @log(1 + @exp(-@abs(x)))) * weight_wide;
                    const next = sum + value;
                    if (@abs(sum) >= @abs(value)) {
                        correction += (sum - next) + value;
                    } else {
                        correction += (value - next) + sum;
                    }
                    sum = next;
                }
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / (weight_sum * @as(U, @floatFromInt(label_count)));
        }

        /// Multilabel focal loss directly from row-major logits.
        ///
        /// `alpha` weights positive labels, `1 - alpha` weights negative
        /// labels, and `gamma` controls the focusing factor for every flattened
        /// label position. Returns the mean focal loss across all positions.
        pub inline fn multilabelFocalLossWithLogitsRowsSliceAs(logits: []const T, expected_positive: []const bool, label_count: usize, comptime U: type, alpha: U, gamma: U) ?U {
            comptime requireFloatLane(T, "multilabelFocalLossWithLogitsRowsSliceAs");
            comptime requireFloatLane(U, "multilabelFocalLossWithLogitsRowsSliceAs");
            if (label_count == 0 or logits.len == 0 or logits.len % label_count != 0 or expected_positive.len < logits.len) return null;
            if (alpha < 0 or alpha > 1 or gamma < 0) return null;

            var sum: U = 0;
            var correction: U = 0;
            for (logits, expected_positive[0..logits.len]) |logit, expected| {
                const x: U = @floatCast(logit);
                const target: U = if (expected) 1 else 0;
                const ce = @max(x, 0) - target * x + @log(1 + @exp(-@abs(x)));
                const probability = if (x >= 0) blk: {
                    const z = @exp(-x);
                    break :blk 1 / (1 + z);
                } else blk: {
                    const z = @exp(x);
                    break :blk z / (1 + z);
                };
                const pt = if (expected) probability else 1 - probability;
                const alpha_t = if (expected) alpha else 1 - alpha;
                const focal = if (gamma == 0) @as(U, 1) else @exp(gamma * @log(@max(1 - pt, 0)));
                const value = alpha_t * focal * ce;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(logits.len));
        }

        /// Sample-weighted multilabel focal loss directly from row-major logits.
        ///
        /// `row_weights` contains one sample weight per row. `alpha` weights
        /// positive labels, `1 - alpha` weights negatives, and `gamma` controls
        /// the focusing factor for every flattened label position.
        pub inline fn weightedMultilabelFocalLossWithLogitsRowsSliceAs(logits: []const T, expected_positive: []const bool, row_weights: []const T, label_count: usize, comptime U: type, alpha: U, gamma: U) ?U {
            comptime requireFloatLane(T, "weightedMultilabelFocalLossWithLogitsRowsSliceAs");
            comptime requireFloatLane(U, "weightedMultilabelFocalLossWithLogitsRowsSliceAs");
            if (label_count == 0 or logits.len == 0 or logits.len % label_count != 0 or expected_positive.len < logits.len) return null;
            if (alpha < 0 or alpha > 1 or gamma < 0) return null;
            const row_count = logits.len / label_count;
            if (row_weights.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                weight_sum += weight_wide;
                const offset = row * label_count;
                for (logits[offset..][0..label_count], expected_positive[offset..][0..label_count]) |logit, expected| {
                    const x: U = @floatCast(logit);
                    const target: U = if (expected) 1 else 0;
                    const ce = @max(x, 0) - target * x + @log(1 + @exp(-@abs(x)));
                    const probability = if (x >= 0) blk: {
                        const z = @exp(-x);
                        break :blk 1 / (1 + z);
                    } else blk: {
                        const z = @exp(x);
                        break :blk z / (1 + z);
                    };
                    const pt = if (expected) probability else 1 - probability;
                    const alpha_t = if (expected) alpha else 1 - alpha;
                    const focal = if (gamma == 0) @as(U, 1) else @exp(gamma * @log(@max(1 - pt, 0)));
                    const value = alpha_t * focal * ce * weight_wide;
                    const next = sum + value;
                    if (@abs(sum) >= @abs(value)) {
                        correction += (sum - next) + value;
                    } else {
                        correction += (value - next) + sum;
                    }
                    sum = next;
                }
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / (weight_sum * @as(U, @floatFromInt(label_count)));
        }

        /// Multilabel Hamming loss for row-major binary indicator labels.
        ///
        /// `expected` contains `row_count * label_count` indicators. Values
        /// equal to `positive` are treated as true; every other value is false.
        /// Returns the fraction of label positions where expected/predicted
        /// truth values differ, or null for invalid dimensions/empty input.
        pub inline fn multilabelHammingLossRowsSliceAs(expected: []const T, predicted: []const T, label_count: usize, positive: T, comptime U: type) ?U {
            comptime requireFloatLane(U, "multilabelHammingLossRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;

            const positive_v = splat(positive);
            var mismatches: usize = 0;
            var i: usize = 0;
            while (i + lanes <= expected.len) : (i += lanes) {
                const expected_positive = load(expected[i..]).eq(positive_v);
                const predicted_positive = load(predicted[i..]).eq(positive_v);
                mismatches += @as(usize, @intCast(expected_positive.bitXor(predicted_positive).count()));
            }
            while (i < expected.len) : (i += 1) {
                mismatches += @intFromBool((expected[i] == positive) != (predicted[i] == positive));
            }
            return @as(U, @floatFromInt(mismatches)) / @as(U, @floatFromInt(expected.len));
        }

        pub fn MultilabelJaccard(comptime U: type) type {
            comptime requireFloatLane(U, "MultilabelJaccard");
            return struct {
                sample_average_jaccard: U,
                micro_jaccard: U,
                valid_row_count: usize,
                micro_union_count: usize,
            };
        }

        /// Multilabel Jaccard/IoU for row-major binary indicator labels.
        ///
        /// Values equal to `positive` are treated as true; every other value is
        /// false. Per-row Jaccard is skipped for rows whose expected and
        /// predicted sets are both empty. Micro Jaccard is computed from global
        /// intersection/union counts. Returns null for invalid dimensions,
        /// empty input, or no non-empty union.
        pub inline fn multilabelJaccardRowsSliceAs(expected: []const T, predicted: []const T, label_count: usize, positive: T, comptime U: type) ?MultilabelJaccard(U) {
            comptime requireFloatLane(U, "multilabelJaccardRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;

            var sample_sum: U = 0;
            var valid_row_count: usize = 0;
            var micro_intersection_count: usize = 0;
            var micro_union_count: usize = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                var row_intersection_count: usize = 0;
                var row_union_count: usize = 0;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    const expected_positive = expected[index] == positive;
                    const predicted_positive = predicted[index] == positive;
                    if (expected_positive and predicted_positive) row_intersection_count += 1;
                    if (expected_positive or predicted_positive) row_union_count += 1;
                }
                micro_intersection_count += row_intersection_count;
                micro_union_count += row_union_count;
                if (row_union_count > 0) {
                    sample_sum += @as(U, @floatFromInt(row_intersection_count)) / @as(U, @floatFromInt(row_union_count));
                    valid_row_count += 1;
                }
            }

            if (valid_row_count == 0 or micro_union_count == 0) return null;
            return .{
                .sample_average_jaccard = sample_sum / @as(U, @floatFromInt(valid_row_count)),
                .micro_jaccard = @as(U, @floatFromInt(micro_intersection_count)) / @as(U, @floatFromInt(micro_union_count)),
                .valid_row_count = valid_row_count,
                .micro_union_count = micro_union_count,
            };
        }

        pub fn MultilabelMacroMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "MultilabelMacroMetrics");
            return struct {
                macro_precision: ?U,
                macro_recall: ?U,
                macro_f1_score: ?U,
                weighted_precision: ?U,
                weighted_recall: ?U,
                weighted_f1_score: ?U,
                valid_label_count: usize,
                weighted_support: usize,
            };
        }

        /// Macro and support-weighted multilabel precision/recall/F1 by label.
        ///
        /// Each label column is treated as a one-vs-rest binary problem.
        /// Undefined per-label precision/recall/F1 values are skipped for their
        /// corresponding macro and weighted averages; weighted averages use each
        /// label's positive support. Values equal to `positive` are true.
        pub inline fn multilabelMacroMetricsRowsSliceAs(expected: []const T, predicted: []const T, label_count: usize, positive: T, comptime U: type) ?MultilabelMacroMetrics(U) {
            comptime requireFloatLane(U, "multilabelMacroMetricsRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;

            var precision_sum: U = 0;
            var precision_count: usize = 0;
            var recall_sum: U = 0;
            var recall_count: usize = 0;
            var f1_sum: U = 0;
            var f1_count: usize = 0;
            var weighted_precision_sum: U = 0;
            var weighted_precision_support: usize = 0;
            var weighted_recall_sum: U = 0;
            var weighted_recall_support: usize = 0;
            var weighted_f1_sum: U = 0;
            var weighted_f1_support: usize = 0;
            var valid_label_count: usize = 0;

            var label_index: usize = 0;
            while (label_index < label_count) : (label_index += 1) {
                var true_positive_count: usize = 0;
                var false_positive_count: usize = 0;
                var false_negative_count: usize = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    const index = row * label_count + label_index;
                    const expected_positive = expected[index] == positive;
                    const predicted_positive = predicted[index] == positive;
                    if (expected_positive and predicted_positive) {
                        true_positive_count += 1;
                    } else if (!expected_positive and predicted_positive) {
                        false_positive_count += 1;
                    } else if (expected_positive and !predicted_positive) {
                        false_negative_count += 1;
                    }
                }

                const expected_support = true_positive_count + false_negative_count;
                if (expected_support > 0) valid_label_count += 1;
                const support: U = @floatFromInt(expected_support);
                const precision_den = true_positive_count + false_positive_count;
                const recall_den = expected_support;
                const precision: ?U = if (precision_den == 0) null else @as(U, @floatFromInt(true_positive_count)) / @as(U, @floatFromInt(precision_den));
                const recall: ?U = if (recall_den == 0) null else @as(U, @floatFromInt(true_positive_count)) / @as(U, @floatFromInt(recall_den));

                if (precision) |precision_value| {
                    precision_sum += precision_value;
                    precision_count += 1;
                    if (expected_support > 0) {
                        weighted_precision_sum += precision_value * support;
                        weighted_precision_support += expected_support;
                    }
                    if (recall) |recall_value| {
                        if (precision_value + recall_value != 0) {
                            const f1_value = (2 * precision_value * recall_value) / (precision_value + recall_value);
                            f1_sum += f1_value;
                            f1_count += 1;
                            if (expected_support > 0) {
                                weighted_f1_sum += f1_value * support;
                                weighted_f1_support += expected_support;
                            }
                        }
                    }
                }
                if (recall) |recall_value| {
                    recall_sum += recall_value;
                    recall_count += 1;
                    if (expected_support > 0) {
                        weighted_recall_sum += recall_value * support;
                        weighted_recall_support += expected_support;
                    }
                }
            }

            if (valid_label_count == 0) return null;
            return .{
                .macro_precision = if (precision_count == 0) null else precision_sum / @as(U, @floatFromInt(precision_count)),
                .macro_recall = if (recall_count == 0) null else recall_sum / @as(U, @floatFromInt(recall_count)),
                .macro_f1_score = if (f1_count == 0) null else f1_sum / @as(U, @floatFromInt(f1_count)),
                .weighted_precision = if (weighted_precision_support == 0) null else weighted_precision_sum / @as(U, @floatFromInt(weighted_precision_support)),
                .weighted_recall = if (weighted_recall_support == 0) null else weighted_recall_sum / @as(U, @floatFromInt(weighted_recall_support)),
                .weighted_f1_score = if (weighted_f1_support == 0) null else weighted_f1_sum / @as(U, @floatFromInt(weighted_f1_support)),
                .valid_label_count = valid_label_count,
                .weighted_support = weighted_recall_support,
            };
        }

        /// Sample-weighted micro-averaged multilabel confusion counts for row-major indicators.
        ///
        /// Values equal to `positive` are treated as true; every other value is
        /// false. `row_weights` contains one non-negative sample weight per row;
        /// zero-weight rows do not contribute. Counts pool weighted label
        /// positions across all rows.
        pub inline fn weightedMultilabelMicroCountsRowsSliceAs(
            expected: []const T,
            predicted: []const T,
            label_count: usize,
            positive: T,
            comptime U: type,
            row_weights: []const U,
        ) ?WeightedBinaryClassificationCounts(U) {
            comptime requireFloatLane(U, "weightedMultilabelMicroCountsRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;
            if (row_weights.len < row_count) return null;

            var counts: WeightedBinaryClassificationCounts(U) = .{
                .true_positive = 0,
                .false_positive = 0,
                .true_negative = 0,
                .false_negative = 0,
            };
            var row: usize = 0;
            var total_weight: U = 0;
            while (row < row_count) : (row += 1) {
                const weight = row_weights[row];
                if (weight < 0) return null;
                if (weight == 0) continue;
                total_weight += weight;
                const offset = row * label_count;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = offset + label_index;
                    const expected_positive = expected[index] == positive;
                    const predicted_positive = predicted[index] == positive;
                    if (expected_positive) {
                        if (predicted_positive) {
                            counts.true_positive += weight;
                        } else {
                            counts.false_negative += weight;
                        }
                    } else if (predicted_positive) {
                        counts.false_positive += weight;
                    } else {
                        counts.true_negative += weight;
                    }
                }
            }
            if (total_weight == 0) return null;
            return counts;
        }

        /// Sample-weighted micro-averaged multilabel accuracy/precision/recall/F1/MCC metrics.
        pub inline fn weightedMultilabelMicroMetricsRowsSliceAs(
            expected: []const T,
            predicted: []const T,
            label_count: usize,
            positive: T,
            comptime U: type,
            row_weights: []const U,
        ) ?WeightedBinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "weightedMultilabelMicroMetricsRowsSliceAs");
            const counts = weightedMultilabelMicroCountsRowsSliceAs(expected, predicted, label_count, positive, U, row_weights) orelse return null;
            return weightedBinaryClassificationMetricsFromCountsAs(U, counts);
        }

        /// Sample-weighted multilabel Hamming loss for row-major binary indicator labels.
        pub inline fn weightedMultilabelHammingLossRowsSliceAs(
            expected: []const T,
            predicted: []const T,
            label_count: usize,
            positive: T,
            comptime U: type,
            row_weights: []const U,
        ) ?U {
            comptime requireFloatLane(U, "weightedMultilabelHammingLossRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;
            if (row_weights.len < row_count) return null;

            var weighted_mismatches: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight = row_weights[row];
                if (weight < 0) return null;
                if (weight == 0) continue;
                total_weight += weight;
                const offset = row * label_count;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = offset + label_index;
                    if ((expected[index] == positive) != (predicted[index] == positive)) {
                        weighted_mismatches += weight;
                    }
                }
            }
            if (total_weight == 0) return null;
            return weighted_mismatches / (total_weight * @as(U, @floatFromInt(label_count)));
        }

        /// Sample-weighted multilabel subset accuracy (exact-match ratio).
        pub inline fn weightedMultilabelSubsetAccuracyRowsSliceAs(
            expected: []const T,
            predicted: []const T,
            label_count: usize,
            positive: T,
            comptime U: type,
            row_weights: []const U,
        ) ?U {
            comptime requireFloatLane(U, "weightedMultilabelSubsetAccuracyRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;
            if (row_weights.len < row_count) return null;

            var exact_weight: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight = row_weights[row];
                if (weight < 0) return null;
                if (weight == 0) continue;
                total_weight += weight;
                var row_matches = true;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    if ((expected[index] == positive) != (predicted[index] == positive)) {
                        row_matches = false;
                        break;
                    }
                }
                if (row_matches) exact_weight += weight;
            }
            if (total_weight == 0) return null;
            return exact_weight / total_weight;
        }

        pub fn WeightedMultilabelJaccard(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedMultilabelJaccard");
            return struct {
                sample_average_jaccard: U,
                micro_jaccard: U,
                valid_row_weight: U,
                micro_union_weight: U,
            };
        }

        /// Sample-weighted multilabel Jaccard/IoU for row-major binary indicator labels.
        pub inline fn weightedMultilabelJaccardRowsSliceAs(
            expected: []const T,
            predicted: []const T,
            label_count: usize,
            positive: T,
            comptime U: type,
            row_weights: []const U,
        ) ?WeightedMultilabelJaccard(U) {
            comptime requireFloatLane(U, "weightedMultilabelJaccardRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;
            if (row_weights.len < row_count) return null;

            var sample_sum: U = 0;
            var valid_row_weight: U = 0;
            var micro_intersection_weight: U = 0;
            var micro_union_weight: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const weight = row_weights[row];
                if (weight < 0) return null;
                if (weight == 0) continue;
                total_weight += weight;
                var row_intersection_count: usize = 0;
                var row_union_count: usize = 0;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    const expected_positive = expected[index] == positive;
                    const predicted_positive = predicted[index] == positive;
                    if (expected_positive and predicted_positive) row_intersection_count += 1;
                    if (expected_positive or predicted_positive) row_union_count += 1;
                }
                micro_intersection_weight += weight * @as(U, @floatFromInt(row_intersection_count));
                micro_union_weight += weight * @as(U, @floatFromInt(row_union_count));
                if (row_union_count > 0) {
                    sample_sum += weight * @as(U, @floatFromInt(row_intersection_count)) / @as(U, @floatFromInt(row_union_count));
                    valid_row_weight += weight;
                }
            }

            if (total_weight == 0 or valid_row_weight == 0 or micro_union_weight == 0) return null;
            return .{
                .sample_average_jaccard = sample_sum / valid_row_weight,
                .micro_jaccard = micro_intersection_weight / micro_union_weight,
                .valid_row_weight = valid_row_weight,
                .micro_union_weight = micro_union_weight,
            };
        }

        pub fn WeightedMultilabelMacroMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedMultilabelMacroMetrics");
            return struct {
                macro_precision: ?U,
                macro_recall: ?U,
                macro_f1_score: ?U,
                weighted_precision: ?U,
                weighted_recall: ?U,
                weighted_f1_score: ?U,
                valid_label_count: usize,
                weighted_support: U,
            };
        }

        /// Sample-weighted macro and support-weighted multilabel precision/recall/F1 by label.
        pub inline fn weightedMultilabelMacroMetricsRowsSliceAs(
            expected: []const T,
            predicted: []const T,
            label_count: usize,
            positive: T,
            comptime U: type,
            row_weights: []const U,
        ) ?WeightedMultilabelMacroMetrics(U) {
            comptime requireFloatLane(U, "weightedMultilabelMacroMetricsRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;
            if (row_weights.len < row_count) return null;

            var total_weight: U = 0;
            for (row_weights[0..row_count]) |weight| {
                if (weight < 0) return null;
                total_weight += weight;
            }
            if (total_weight == 0) return null;

            var precision_sum: U = 0;
            var precision_count: usize = 0;
            var recall_sum: U = 0;
            var recall_count: usize = 0;
            var f1_sum: U = 0;
            var f1_count: usize = 0;
            var weighted_precision_sum: U = 0;
            var weighted_precision_support: U = 0;
            var weighted_recall_sum: U = 0;
            var weighted_recall_support: U = 0;
            var weighted_f1_sum: U = 0;
            var weighted_f1_support: U = 0;
            var valid_label_count: usize = 0;

            var label_index: usize = 0;
            while (label_index < label_count) : (label_index += 1) {
                var true_positive_weight: U = 0;
                var false_positive_weight: U = 0;
                var false_negative_weight: U = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    const weight = row_weights[row];
                    if (weight == 0) continue;
                    const index = row * label_count + label_index;
                    const expected_positive = expected[index] == positive;
                    const predicted_positive = predicted[index] == positive;
                    if (expected_positive and predicted_positive) {
                        true_positive_weight += weight;
                    } else if (!expected_positive and predicted_positive) {
                        false_positive_weight += weight;
                    } else if (expected_positive and !predicted_positive) {
                        false_negative_weight += weight;
                    }
                }

                const expected_support = true_positive_weight + false_negative_weight;
                if (expected_support > 0) valid_label_count += 1;
                const precision_den = true_positive_weight + false_positive_weight;
                const recall_den = expected_support;
                const precision: ?U = if (precision_den == 0) null else true_positive_weight / precision_den;
                const recall: ?U = if (recall_den == 0) null else true_positive_weight / recall_den;

                if (precision) |precision_value| {
                    precision_sum += precision_value;
                    precision_count += 1;
                    if (expected_support > 0) {
                        weighted_precision_sum += precision_value * expected_support;
                        weighted_precision_support += expected_support;
                    }
                    if (recall) |recall_value| {
                        if (precision_value + recall_value != 0) {
                            const f1_value = (2 * precision_value * recall_value) / (precision_value + recall_value);
                            f1_sum += f1_value;
                            f1_count += 1;
                            if (expected_support > 0) {
                                weighted_f1_sum += f1_value * expected_support;
                                weighted_f1_support += expected_support;
                            }
                        }
                    }
                }
                if (recall) |recall_value| {
                    recall_sum += recall_value;
                    recall_count += 1;
                    if (expected_support > 0) {
                        weighted_recall_sum += recall_value * expected_support;
                        weighted_recall_support += expected_support;
                    }
                }
            }

            if (valid_label_count == 0) return null;
            return .{
                .macro_precision = if (precision_count == 0) null else precision_sum / @as(U, @floatFromInt(precision_count)),
                .macro_recall = if (recall_count == 0) null else recall_sum / @as(U, @floatFromInt(recall_count)),
                .macro_f1_score = if (f1_count == 0) null else f1_sum / @as(U, @floatFromInt(f1_count)),
                .weighted_precision = if (weighted_precision_support == 0) null else weighted_precision_sum / weighted_precision_support,
                .weighted_recall = if (weighted_recall_support == 0) null else weighted_recall_sum / weighted_recall_support,
                .weighted_f1_score = if (weighted_f1_support == 0) null else weighted_f1_sum / weighted_f1_support,
                .valid_label_count = valid_label_count,
                .weighted_support = weighted_recall_support,
            };
        }

        /// Micro-averaged multilabel confusion counts for row-major indicators.
        ///
        /// Values equal to `positive` are treated as true; every other value is
        /// false. The returned counts pool all label positions across all rows.
        pub inline fn multilabelMicroCountsRowsSlice(expected: []const T, predicted: []const T, label_count: usize, positive: T) ?BinaryClassificationCounts {
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            return binaryClassificationCountsSlice(expected, predicted, positive);
        }

        /// Micro-averaged multilabel accuracy/precision/recall/F1/MCC metrics.
        ///
        /// This is equivalent to computing binary classification metrics after
        /// flattening all row-major label positions, with extra validation for
        /// `label_count` row shape.
        pub inline fn multilabelMicroMetricsRowsSliceAs(expected: []const T, predicted: []const T, label_count: usize, positive: T, comptime U: type) ?BinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "multilabelMicroMetricsRowsSliceAs");
            const counts = multilabelMicroCountsRowsSlice(expected, predicted, label_count, positive) orelse return null;
            return binaryClassificationMetricsFromCountsAs(counts, U);
        }

        /// Multilabel subset accuracy (exact-match ratio) for row-major binary labels.
        ///
        /// A row is correct only when all `label_count` truth values match.
        /// Values equal to `positive` are treated as true; every other value is
        /// false. Returns null for invalid dimensions or empty input.
        pub inline fn multilabelSubsetAccuracyRowsSliceAs(expected: []const T, predicted: []const T, label_count: usize, positive: T, comptime U: type) ?U {
            comptime requireFloatLane(U, "multilabelSubsetAccuracyRowsSliceAs");
            if (label_count == 0 or expected.len == 0 or expected.len % label_count != 0 or predicted.len < expected.len) return null;
            const row_count = expected.len / label_count;

            var exact_matches: usize = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                var row_matches = true;
                var label_index: usize = 0;
                while (label_index < label_count) : (label_index += 1) {
                    const index = row * label_count + label_index;
                    if ((expected[index] == positive) != (predicted[index] == positive)) {
                        row_matches = false;
                        break;
                    }
                }
                exact_matches += @intFromBool(row_matches);
            }
            return @as(U, @floatFromInt(exact_matches)) / @as(U, @floatFromInt(row_count));
        }

        inline fn labelIndexForClass(value: T, class_count: usize) ?usize {
            comptime requireIntLane(T, "multiclass label indexes");
            if (comptime @typeInfo(T).int.signedness == .signed) {
                if (value < 0) return null;
            }
            const index: usize = @intCast(value);
            if (index >= class_count) return null;
            return index;
        }

        /// Builds a row-major multiclass confusion matrix.
        ///
        /// Rows are expected labels, columns are predicted labels, and every
        /// label must be in `0..class_count`. Returns the number of examples
        /// counted, or null for empty input, mismatched lengths, invalid class
        /// counts, insufficient output, or out-of-range labels.
        pub inline fn multiclassConfusionMatrixSlice(
            expected: []const T,
            predicted: []const T,
            class_count: usize,
            output_counts: []usize,
        ) ?usize {
            comptime requireIntLane(T, "multiclassConfusionMatrixSlice");
            if (expected.len == 0 or predicted.len < expected.len or class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (output_counts.len < matrix_len) return null;
            @memset(output_counts[0..matrix_len], 0);
            for (expected, predicted[0..expected.len]) |expected_label, predicted_label| {
                const expected_index = labelIndexForClass(expected_label, class_count) orelse return null;
                const predicted_index = labelIndexForClass(predicted_label, class_count) orelse return null;
                output_counts[expected_index * class_count + predicted_index] += 1;
            }
            return expected.len;
        }

        /// Builds a sample-weighted row-major multiclass confusion matrix.
        ///
        /// Rows are expected labels, columns are predicted labels, and every
        /// label must be in `0..class_count`. `sample_weights` contains one
        /// non-negative weight per example; zero-weight examples are skipped.
        /// The output matrix stores weighted counts as `U`, and the return
        /// value is total nonzero sample weight.
        pub inline fn weightedMulticlassConfusionMatrixSliceAs(
            expected: []const T,
            predicted: []const T,
            class_count: usize,
            comptime U: type,
            sample_weights: []const U,
            output_weights: []U,
        ) ?U {
            comptime requireIntLane(T, "weightedMulticlassConfusionMatrixSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassConfusionMatrixSliceAs");
            if (expected.len == 0 or predicted.len < expected.len or sample_weights.len < expected.len or class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (output_weights.len < matrix_len) return null;

            @memset(output_weights[0..matrix_len], 0);
            var total_weight: U = 0;
            for (expected, predicted[0..expected.len], sample_weights[0..expected.len]) |expected_label, predicted_label, weight| {
                const expected_index = labelIndexForClass(expected_label, class_count) orelse return null;
                const predicted_index = labelIndexForClass(predicted_label, class_count) orelse return null;
                if (weight < 0) return null;
                if (weight == 0) continue;
                output_weights[expected_index * class_count + predicted_index] += weight;
                total_weight += weight;
            }
            if (total_weight == 0) return null;
            return total_weight;
        }

        /// Computes accuracy from a row-major multiclass confusion matrix.
        pub inline fn multiclassAccuracyFromConfusionMatrixAs(confusion_matrix: []const usize, class_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(U, "multiclassAccuracyFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;
            var correct: usize = 0;
            var total: usize = 0;
            var row: usize = 0;
            while (row < class_count) : (row += 1) {
                var column: usize = 0;
                while (column < class_count) : (column += 1) {
                    const count = confusion_matrix[row * class_count + column];
                    total += count;
                    if (row == column) correct += count;
                }
            }
            if (total == 0) return null;
            return @as(U, @floatFromInt(correct)) / @as(U, @floatFromInt(total));
        }

        /// Computes multiclass Matthews correlation coefficient (MCC) from a
        /// row-major confusion matrix.
        ///
        /// Uses the Gorodkin multiclass generalization:
        /// `(c*s - sum_k(pred_k * true_k)) /
        /// sqrt((s^2 - sum_k(pred_k^2)) * (s^2 - sum_k(true_k^2)))`, where
        /// `c` is trace and `s` is total support. Returns null for invalid
        /// dimensions, empty matrices, or zero denominator.
        pub inline fn multiclassMatthewsCorrelationFromConfusionMatrixAs(confusion_matrix: []const usize, class_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(U, "multiclassMatthewsCorrelationFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var correct: usize = 0;
            var total: usize = 0;
            var expected_predicted_sum: U = 0;
            var expected_sq_sum: U = 0;
            var predicted_sq_sum: U = 0;
            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var expected_total_count: usize = 0;
                var predicted_total_count: usize = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    const row_count = confusion_matrix[class_index * class_count + other_index];
                    const column_count = confusion_matrix[other_index * class_count + class_index];
                    expected_total_count += row_count;
                    predicted_total_count += column_count;
                    total += row_count;
                }
                correct += confusion_matrix[class_index * class_count + class_index];
                const expected_total: U = @floatFromInt(expected_total_count);
                const predicted_total: U = @floatFromInt(predicted_total_count);
                expected_predicted_sum += expected_total * predicted_total;
                expected_sq_sum += expected_total * expected_total;
                predicted_sq_sum += predicted_total * predicted_total;
            }
            if (total == 0) return null;

            const total_float: U = @floatFromInt(total);
            const total_sq = total_float * total_float;
            const left = total_sq - predicted_sq_sum;
            const right = total_sq - expected_sq_sum;
            if (left <= 0 or right <= 0) return null;
            const denominator = @sqrt(left * right);
            if (denominator == 0) return null;
            return (@as(U, @floatFromInt(correct)) * total_float - expected_predicted_sum) / denominator;
        }

        /// Computes Cohen's kappa from a row-major multiclass confusion matrix.
        ///
        /// Returns null for invalid dimensions, empty matrices, or when the
        /// expected-agreement denominator is zero (for example no class
        /// variability). The result uses the unweighted multiclass kappa:
        /// `(observed_accuracy - expected_accuracy) / (1 - expected_accuracy)`.
        pub inline fn multiclassCohensKappaFromConfusionMatrixAs(confusion_matrix: []const usize, class_count: usize, comptime U: type) ?U {
            comptime requireFloatLane(U, "multiclassCohensKappaFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var correct: usize = 0;
            var total: usize = 0;
            var expected_agreement_numer: U = 0;
            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var expected_total_count: usize = 0;
                var predicted_total_count: usize = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    const row_count = confusion_matrix[class_index * class_count + other_index];
                    const column_count = confusion_matrix[other_index * class_count + class_index];
                    expected_total_count += row_count;
                    predicted_total_count += column_count;
                    total += row_count;
                }
                correct += confusion_matrix[class_index * class_count + class_index];
                expected_agreement_numer += @as(U, @floatFromInt(expected_total_count)) * @as(U, @floatFromInt(predicted_total_count));
            }
            if (total == 0) return null;

            const total_float: U = @floatFromInt(total);
            const observed_agreement = @as(U, @floatFromInt(correct)) / total_float;
            const expected_agreement = expected_agreement_numer / (total_float * total_float);
            const denominator = 1 - expected_agreement;
            if (denominator == 0) return null;
            return (observed_agreement - expected_agreement) / denominator;
        }

        pub fn MulticlassJaccard(comptime U: type) type {
            comptime requireFloatLane(U, "MulticlassJaccard");
            return struct {
                macro_jaccard: U,
                weighted_jaccard: U,
                valid_class_count: usize,
                weighted_support: usize,
            };
        }

        /// Computes macro and support-weighted multiclass Jaccard/IoU from a
        /// row-major confusion matrix.
        ///
        /// Per-class Jaccard is `TP / (TP + FP + FN)`. Classes with empty
        /// union are skipped. Weighted Jaccard uses each expected class count
        /// as support. Returns null for invalid dimensions, all-zero matrices,
        /// or no class with positive support.
        pub inline fn multiclassJaccardFromConfusionMatrixAs(confusion_matrix: []const usize, class_count: usize, comptime U: type) ?MulticlassJaccard(U) {
            comptime requireFloatLane(U, "multiclassJaccardFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var macro_sum: U = 0;
            var valid_class_count: usize = 0;
            var weighted_sum: U = 0;
            var weighted_support: usize = 0;
            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                const true_positive_count = confusion_matrix[class_index * class_count + class_index];
                var expected_total_count: usize = 0;
                var predicted_total_count: usize = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    expected_total_count += confusion_matrix[class_index * class_count + other_index];
                    predicted_total_count += confusion_matrix[other_index * class_count + class_index];
                }

                const union_count = expected_total_count + predicted_total_count - true_positive_count;
                if (union_count == 0) continue;
                const jaccard = @as(U, @floatFromInt(true_positive_count)) / @as(U, @floatFromInt(union_count));
                macro_sum += jaccard;
                valid_class_count += 1;
                if (expected_total_count > 0) {
                    const support: U = @floatFromInt(expected_total_count);
                    weighted_sum += jaccard * support;
                    weighted_support += expected_total_count;
                }
            }

            if (valid_class_count == 0 or weighted_support == 0) return null;
            return .{
                .macro_jaccard = macro_sum / @as(U, @floatFromInt(valid_class_count)),
                .weighted_jaccard = weighted_sum / @as(U, @floatFromInt(weighted_support)),
                .valid_class_count = valid_class_count,
                .weighted_support = weighted_support,
            };
        }

        pub fn MulticlassMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "MulticlassMetrics");
            return struct {
                accuracy: U,
                macro_precision: ?U,
                macro_recall: ?U,
                macro_f1_score: ?U,
                weighted_precision: ?U,
                weighted_recall: ?U,
                weighted_f1_score: ?U,
                macro_jaccard: ?U,
                weighted_jaccard: ?U,
                matthews_correlation: ?U,
                cohens_kappa: ?U,
            };
        }

        /// Computes accuracy, macro/support-weighted precision/recall/F1 and
        /// Jaccard/IoU, Matthews correlation, and Cohen's kappa from a
        /// row-major multiclass confusion matrix.
        ///
        /// Per-class precision is skipped when a class has no predictions;
        /// per-class recall is skipped when a class has no expected examples;
        /// per-class F1 is skipped when precision or recall is undefined.
        /// Weighted averages use each expected class count as support and only
        /// include classes whose corresponding per-class metric is defined.
        pub inline fn multiclassMetricsFromConfusionMatrixAs(confusion_matrix: []const usize, class_count: usize, comptime U: type) ?MulticlassMetrics(U) {
            comptime requireFloatLane(U, "multiclassMetricsFromConfusionMatrixAs");
            const accuracy = multiclassAccuracyFromConfusionMatrixAs(confusion_matrix, class_count, U) orelse return null;
            const jaccard = multiclassJaccardFromConfusionMatrixAs(confusion_matrix, class_count, U) orelse null;
            const matthews_correlation = multiclassMatthewsCorrelationFromConfusionMatrixAs(confusion_matrix, class_count, U) orelse null;
            const cohens_kappa = multiclassCohensKappaFromConfusionMatrixAs(confusion_matrix, class_count, U) orelse null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var precision_sum: U = 0;
            var precision_count: usize = 0;
            var recall_sum: U = 0;
            var recall_count: usize = 0;
            var f1_sum: U = 0;
            var f1_count: usize = 0;
            var weighted_precision_sum: U = 0;
            var weighted_precision_support: usize = 0;
            var weighted_recall_sum: U = 0;
            var weighted_recall_support: usize = 0;
            var weighted_f1_sum: U = 0;
            var weighted_f1_support: usize = 0;

            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                const true_positive: U = @floatFromInt(confusion_matrix[class_index * class_count + class_index]);
                var predicted_total_count: usize = 0;
                var expected_total_count: usize = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    expected_total_count += confusion_matrix[class_index * class_count + other_index];
                    predicted_total_count += confusion_matrix[other_index * class_count + class_index];
                }

                const precision: ?U = if (predicted_total_count == 0)
                    null
                else
                    true_positive / @as(U, @floatFromInt(predicted_total_count));
                const recall: ?U = if (expected_total_count == 0)
                    null
                else
                    true_positive / @as(U, @floatFromInt(expected_total_count));

                const support: U = @floatFromInt(expected_total_count);
                if (precision) |precision_value| {
                    precision_sum += precision_value;
                    precision_count += 1;
                    if (expected_total_count > 0) {
                        weighted_precision_sum += precision_value * support;
                        weighted_precision_support += expected_total_count;
                    }
                    if (recall) |recall_value| {
                        if (precision_value + recall_value != 0) {
                            const f1_value = (2 * precision_value * recall_value) / (precision_value + recall_value);
                            f1_sum += f1_value;
                            f1_count += 1;
                            if (expected_total_count > 0) {
                                weighted_f1_sum += f1_value * support;
                                weighted_f1_support += expected_total_count;
                            }
                        }
                    }
                }
                if (recall) |recall_value| {
                    recall_sum += recall_value;
                    recall_count += 1;
                    if (expected_total_count > 0) {
                        weighted_recall_sum += recall_value * support;
                        weighted_recall_support += expected_total_count;
                    }
                }
            }

            return .{
                .accuracy = accuracy,
                .macro_precision = if (precision_count == 0) null else precision_sum / @as(U, @floatFromInt(precision_count)),
                .macro_recall = if (recall_count == 0) null else recall_sum / @as(U, @floatFromInt(recall_count)),
                .macro_f1_score = if (f1_count == 0) null else f1_sum / @as(U, @floatFromInt(f1_count)),
                .weighted_precision = if (weighted_precision_support == 0) null else weighted_precision_sum / @as(U, @floatFromInt(weighted_precision_support)),
                .weighted_recall = if (weighted_recall_support == 0) null else weighted_recall_sum / @as(U, @floatFromInt(weighted_recall_support)),
                .weighted_f1_score = if (weighted_f1_support == 0) null else weighted_f1_sum / @as(U, @floatFromInt(weighted_f1_support)),
                .macro_jaccard = if (jaccard) |jaccard_value| jaccard_value.macro_jaccard else null,
                .weighted_jaccard = if (jaccard) |jaccard_value| jaccard_value.weighted_jaccard else null,
                .matthews_correlation = matthews_correlation,
                .cohens_kappa = cohens_kappa,
            };
        }

        /// Computes accuracy from a row-major sample-weighted multiclass
        /// confusion matrix.
        pub inline fn weightedMulticlassAccuracyFromConfusionMatrixAs(comptime U: type, confusion_matrix: []const U, class_count: usize) ?U {
            comptime requireFloatLane(U, "weightedMulticlassAccuracyFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;
            var correct: U = 0;
            var total: U = 0;
            var row: usize = 0;
            while (row < class_count) : (row += 1) {
                var column: usize = 0;
                while (column < class_count) : (column += 1) {
                    const weight = confusion_matrix[row * class_count + column];
                    if (weight < 0) return null;
                    total += weight;
                    if (row == column) correct += weight;
                }
            }
            if (total == 0) return null;
            return correct / total;
        }

        /// Computes multiclass Matthews correlation coefficient (MCC) from a
        /// row-major sample-weighted multiclass confusion matrix.
        ///
        /// This is the weighted analogue of
        /// `multiclassMatthewsCorrelationFromConfusionMatrixAs`: each cell is a
        /// non-negative support weight rather than an integer count.
        pub inline fn weightedMulticlassMatthewsCorrelationFromConfusionMatrixAs(comptime U: type, confusion_matrix: []const U, class_count: usize) ?U {
            comptime requireFloatLane(U, "weightedMulticlassMatthewsCorrelationFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var correct: U = 0;
            var total: U = 0;
            var expected_predicted_sum: U = 0;
            var expected_sq_sum: U = 0;
            var predicted_sq_sum: U = 0;
            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var expected_total: U = 0;
                var predicted_total: U = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    const row_weight = confusion_matrix[class_index * class_count + other_index];
                    const column_weight = confusion_matrix[other_index * class_count + class_index];
                    if (row_weight < 0 or column_weight < 0) return null;
                    expected_total += row_weight;
                    predicted_total += column_weight;
                    total += row_weight;
                }
                correct += confusion_matrix[class_index * class_count + class_index];
                expected_predicted_sum += expected_total * predicted_total;
                expected_sq_sum += expected_total * expected_total;
                predicted_sq_sum += predicted_total * predicted_total;
            }
            if (total == 0) return null;

            const total_sq = total * total;
            const left = total_sq - predicted_sq_sum;
            const right = total_sq - expected_sq_sum;
            if (left <= 0 or right <= 0) return null;
            const denominator = @sqrt(left * right);
            if (denominator == 0) return null;
            return (correct * total - expected_predicted_sum) / denominator;
        }

        /// Computes Cohen's kappa from a row-major sample-weighted multiclass
        /// confusion matrix.
        pub inline fn weightedMulticlassCohensKappaFromConfusionMatrixAs(comptime U: type, confusion_matrix: []const U, class_count: usize) ?U {
            comptime requireFloatLane(U, "weightedMulticlassCohensKappaFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var correct: U = 0;
            var total: U = 0;
            var expected_agreement_numer: U = 0;
            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var expected_total: U = 0;
                var predicted_total: U = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    const row_weight = confusion_matrix[class_index * class_count + other_index];
                    const column_weight = confusion_matrix[other_index * class_count + class_index];
                    if (row_weight < 0 or column_weight < 0) return null;
                    expected_total += row_weight;
                    predicted_total += column_weight;
                    total += row_weight;
                }
                correct += confusion_matrix[class_index * class_count + class_index];
                expected_agreement_numer += expected_total * predicted_total;
            }
            if (total == 0) return null;

            const observed_agreement = correct / total;
            const expected_agreement = expected_agreement_numer / (total * total);
            const denominator = 1 - expected_agreement;
            if (denominator == 0) return null;
            return (observed_agreement - expected_agreement) / denominator;
        }

        pub fn WeightedMulticlassJaccard(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedMulticlassJaccard");
            return struct {
                macro_jaccard: U,
                weighted_jaccard: U,
                valid_class_count: usize,
                weighted_support: U,
            };
        }

        /// Computes macro and support-weighted multiclass Jaccard/IoU from a
        /// row-major sample-weighted confusion matrix.
        pub inline fn weightedMulticlassJaccardFromConfusionMatrixAs(comptime U: type, confusion_matrix: []const U, class_count: usize) ?WeightedMulticlassJaccard(U) {
            comptime requireFloatLane(U, "weightedMulticlassJaccardFromConfusionMatrixAs");
            if (class_count == 0) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var macro_sum: U = 0;
            var valid_class_count: usize = 0;
            var weighted_sum: U = 0;
            var weighted_support: U = 0;
            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                const true_positive = confusion_matrix[class_index * class_count + class_index];
                if (true_positive < 0) return null;
                var expected_total: U = 0;
                var predicted_total: U = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    const row_weight = confusion_matrix[class_index * class_count + other_index];
                    const column_weight = confusion_matrix[other_index * class_count + class_index];
                    if (row_weight < 0 or column_weight < 0) return null;
                    expected_total += row_weight;
                    predicted_total += column_weight;
                }

                const union_weight = expected_total + predicted_total - true_positive;
                if (union_weight == 0) continue;
                const jaccard = true_positive / union_weight;
                macro_sum += jaccard;
                valid_class_count += 1;
                if (expected_total > 0) {
                    weighted_sum += jaccard * expected_total;
                    weighted_support += expected_total;
                }
            }

            if (valid_class_count == 0 or weighted_support == 0) return null;
            return .{
                .macro_jaccard = macro_sum / @as(U, @floatFromInt(valid_class_count)),
                .weighted_jaccard = weighted_sum / weighted_support,
                .valid_class_count = valid_class_count,
                .weighted_support = weighted_support,
            };
        }

        pub fn WeightedMulticlassMetrics(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedMulticlassMetrics");
            return struct {
                accuracy: U,
                macro_precision: ?U,
                macro_recall: ?U,
                macro_f1_score: ?U,
                weighted_precision: ?U,
                weighted_recall: ?U,
                weighted_f1_score: ?U,
                macro_jaccard: ?U,
                weighted_jaccard: ?U,
                matthews_correlation: ?U,
                cohens_kappa: ?U,
                weighted_support: U,
            };
        }

        /// Computes accuracy, macro/support-weighted precision/recall/F1 and
        /// Jaccard/IoU, Matthews correlation, and Cohen's kappa from a
        /// row-major sample-weighted multiclass confusion matrix.
        pub inline fn weightedMulticlassMetricsFromConfusionMatrixAs(comptime U: type, confusion_matrix: []const U, class_count: usize) ?WeightedMulticlassMetrics(U) {
            comptime requireFloatLane(U, "weightedMulticlassMetricsFromConfusionMatrixAs");
            const accuracy = weightedMulticlassAccuracyFromConfusionMatrixAs(U, confusion_matrix, class_count) orelse return null;
            const jaccard = weightedMulticlassJaccardFromConfusionMatrixAs(U, confusion_matrix, class_count) orelse null;
            const matthews_correlation = weightedMulticlassMatthewsCorrelationFromConfusionMatrixAs(U, confusion_matrix, class_count) orelse null;
            const cohens_kappa = weightedMulticlassCohensKappaFromConfusionMatrixAs(U, confusion_matrix, class_count) orelse null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (confusion_matrix.len < matrix_len) return null;

            var precision_sum: U = 0;
            var precision_count: usize = 0;
            var recall_sum: U = 0;
            var recall_count: usize = 0;
            var f1_sum: U = 0;
            var f1_count: usize = 0;
            var weighted_precision_sum: U = 0;
            var weighted_precision_support: U = 0;
            var weighted_recall_sum: U = 0;
            var weighted_recall_support: U = 0;
            var weighted_f1_sum: U = 0;
            var weighted_f1_support: U = 0;
            var weighted_support: U = 0;

            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                const true_positive = confusion_matrix[class_index * class_count + class_index];
                if (true_positive < 0) return null;
                var predicted_total: U = 0;
                var expected_total: U = 0;
                var other_index: usize = 0;
                while (other_index < class_count) : (other_index += 1) {
                    const row_weight = confusion_matrix[class_index * class_count + other_index];
                    const column_weight = confusion_matrix[other_index * class_count + class_index];
                    if (row_weight < 0 or column_weight < 0) return null;
                    expected_total += row_weight;
                    predicted_total += column_weight;
                }
                weighted_support += expected_total;

                const precision: ?U = if (predicted_total == 0) null else true_positive / predicted_total;
                const recall: ?U = if (expected_total == 0) null else true_positive / expected_total;

                if (precision) |precision_value| {
                    precision_sum += precision_value;
                    precision_count += 1;
                    if (expected_total > 0) {
                        weighted_precision_sum += precision_value * expected_total;
                        weighted_precision_support += expected_total;
                    }
                    if (recall) |recall_value| {
                        if (precision_value + recall_value != 0) {
                            const f1_value = (2 * precision_value * recall_value) / (precision_value + recall_value);
                            f1_sum += f1_value;
                            f1_count += 1;
                            if (expected_total > 0) {
                                weighted_f1_sum += f1_value * expected_total;
                                weighted_f1_support += expected_total;
                            }
                        }
                    }
                }
                if (recall) |recall_value| {
                    recall_sum += recall_value;
                    recall_count += 1;
                    if (expected_total > 0) {
                        weighted_recall_sum += recall_value * expected_total;
                        weighted_recall_support += expected_total;
                    }
                }
            }
            if (weighted_support == 0) return null;

            return .{
                .accuracy = accuracy,
                .macro_precision = if (precision_count == 0) null else precision_sum / @as(U, @floatFromInt(precision_count)),
                .macro_recall = if (recall_count == 0) null else recall_sum / @as(U, @floatFromInt(recall_count)),
                .macro_f1_score = if (f1_count == 0) null else f1_sum / @as(U, @floatFromInt(f1_count)),
                .weighted_precision = if (weighted_precision_support == 0) null else weighted_precision_sum / weighted_precision_support,
                .weighted_recall = if (weighted_recall_support == 0) null else weighted_recall_sum / weighted_recall_support,
                .weighted_f1_score = if (weighted_f1_support == 0) null else weighted_f1_sum / weighted_f1_support,
                .macro_jaccard = if (jaccard) |jaccard_value| jaccard_value.macro_jaccard else null,
                .weighted_jaccard = if (jaccard) |jaccard_value| jaccard_value.weighted_jaccard else null,
                .matthews_correlation = matthews_correlation,
                .cohens_kappa = cohens_kappa,
                .weighted_support = weighted_support,
            };
        }

        /// Builds a sample-weighted multiclass confusion matrix from label
        /// slices and immediately computes the derived weighted metrics.
        pub inline fn weightedMulticlassMetricsSliceAs(
            expected: []const T,
            predicted: []const T,
            class_count: usize,
            comptime U: type,
            sample_weights: []const U,
            scratch_confusion_weights: []U,
        ) ?WeightedMulticlassMetrics(U) {
            _ = weightedMulticlassConfusionMatrixSliceAs(expected, predicted, class_count, U, sample_weights, scratch_confusion_weights) orelse return null;
            return weightedMulticlassMetricsFromConfusionMatrixAs(U, scratch_confusion_weights, class_count);
        }

        pub fn MulticlassOvrRocAuc(comptime U: type) type {
            comptime requireFloatLane(U, "MulticlassOvrRocAuc");
            return struct {
                macro_auc: U,
                weighted_auc: U,
                valid_class_count: usize,
                weighted_support: usize,
            };
        }

        /// Expected calibration error (ECE) for row-major multiclass probabilities.
        ///
        /// For each row, the predicted label is the argmax probability and the
        /// confidence is that probability. Rows are assigned to `bin_count`
        /// equal-width bins over `[0, 1]`, and ECE is
        /// `sum(bin_size / row_count * abs(avg_confidence - accuracy))`.
        /// Probabilities must be in `[0, 1]`; labels must be in
        /// `0..class_count`; `scratch_bin_confidence_sum`,
        /// `scratch_bin_correct_count`, and `scratch_bin_count` must each have
        /// room for `bin_count` entries.
        pub inline fn multiclassExpectedCalibrationErrorRowsSliceAs(
            probabilities: []const T,
            expected_labels: []const usize,
            class_count: usize,
            bin_count: usize,
            comptime U: type,
            scratch_bin_confidence_sum: []U,
            scratch_bin_correct_count: []usize,
            scratch_bin_count: []usize,
        ) ?U {
            comptime requireFloatLane(T, "multiclassExpectedCalibrationErrorRowsSliceAs");
            comptime requireFloatLane(U, "multiclassExpectedCalibrationErrorRowsSliceAs");
            if (class_count == 0 or bin_count == 0 or probabilities.len == 0 or probabilities.len % class_count != 0) return null;
            const row_count = probabilities.len / class_count;
            if (expected_labels.len < row_count) return null;
            if (scratch_bin_confidence_sum.len < bin_count or scratch_bin_correct_count.len < bin_count or scratch_bin_count.len < bin_count) return null;

            @memset(scratch_bin_confidence_sum[0..bin_count], 0);
            @memset(scratch_bin_correct_count[0..bin_count], 0);
            @memset(scratch_bin_count[0..bin_count], 0);

            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const row_probabilities = probabilities[row * class_count ..][0..class_count];
                var best_label: usize = 0;
                var best_probability = row_probabilities[0];
                if (best_probability < 0 or best_probability > 1) return null;
                var class_index: usize = 1;
                while (class_index < class_count) : (class_index += 1) {
                    const probability = row_probabilities[class_index];
                    if (probability < 0 or probability > 1) return null;
                    if (probability > best_probability) {
                        best_probability = probability;
                        best_label = class_index;
                    }
                }

                var bin_index: usize = @intFromFloat(@floor(@as(U, @floatCast(best_probability)) * @as(U, @floatFromInt(bin_count))));
                if (bin_index >= bin_count) bin_index = bin_count - 1;
                scratch_bin_confidence_sum[bin_index] += @floatCast(best_probability);
                scratch_bin_correct_count[bin_index] += @intFromBool(best_label == expected_label);
                scratch_bin_count[bin_index] += 1;
            }

            var calibration_error: U = 0;
            var bin_index: usize = 0;
            while (bin_index < bin_count) : (bin_index += 1) {
                const count = scratch_bin_count[bin_index];
                if (count == 0) continue;
                const count_float: U = @floatFromInt(count);
                const average_confidence = scratch_bin_confidence_sum[bin_index] / count_float;
                const accuracy = @as(U, @floatFromInt(scratch_bin_correct_count[bin_index])) / count_float;
                calibration_error += (count_float / @as(U, @floatFromInt(row_count))) * @abs(average_confidence - accuracy);
            }
            return calibration_error;
        }

        /// Sample-weighted expected calibration error (ECE) for row-major multiclass probabilities.
        ///
        /// For each row, the predicted label is the argmax probability and the
        /// confidence is that probability. Negative weights are rejected,
        /// zero-weight rows do not contribute, and ECE is weighted by
        /// per-row sample weights.
        pub inline fn weightedMulticlassExpectedCalibrationErrorRowsSliceAs(
            probabilities: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            bin_count: usize,
            comptime U: type,
            scratch_bin_confidence_sum: []U,
            scratch_bin_correct_sum: []U,
            scratch_bin_weight_sum: []U,
        ) ?U {
            comptime requireFloatLane(T, "weightedMulticlassExpectedCalibrationErrorRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassExpectedCalibrationErrorRowsSliceAs");
            if (class_count == 0 or bin_count == 0 or probabilities.len == 0 or probabilities.len % class_count != 0) return null;
            const row_count = probabilities.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count) return null;
            if (scratch_bin_confidence_sum.len < bin_count or scratch_bin_correct_sum.len < bin_count or scratch_bin_weight_sum.len < bin_count) return null;

            @memset(scratch_bin_confidence_sum[0..bin_count], 0);
            @memset(scratch_bin_correct_sum[0..bin_count], 0);
            @memset(scratch_bin_weight_sum[0..bin_count], 0);

            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;

                const row_probabilities = probabilities[row * class_count ..][0..class_count];
                var best_label: usize = 0;
                var best_probability = row_probabilities[0];
                if (best_probability < 0 or best_probability > 1) return null;
                var class_index: usize = 1;
                while (class_index < class_count) : (class_index += 1) {
                    const probability = row_probabilities[class_index];
                    if (probability < 0 or probability > 1) return null;
                    if (probability > best_probability) {
                        best_probability = probability;
                        best_label = class_index;
                    }
                }
                if (weight_wide == 0) continue;

                const confidence: U = @floatCast(best_probability);
                var bin_index: usize = @intFromFloat(@floor(confidence * @as(U, @floatFromInt(bin_count))));
                if (bin_index >= bin_count) bin_index = bin_count - 1;
                scratch_bin_confidence_sum[bin_index] += confidence * weight_wide;
                scratch_bin_correct_sum[bin_index] += @as(U, @floatFromInt(@intFromBool(best_label == expected_label))) * weight_wide;
                scratch_bin_weight_sum[bin_index] += weight_wide;
                total_weight += weight_wide;
            }
            if (total_weight == 0) return null;

            var calibration_error: U = 0;
            var bin_index: usize = 0;
            while (bin_index < bin_count) : (bin_index += 1) {
                const bin_weight = scratch_bin_weight_sum[bin_index];
                if (bin_weight == 0) continue;
                const average_confidence = scratch_bin_confidence_sum[bin_index] / bin_weight;
                const accuracy = scratch_bin_correct_sum[bin_index] / bin_weight;
                calibration_error += (bin_weight / total_weight) * @abs(average_confidence - accuracy);
            }
            return calibration_error;
        }

        /// Mean multiclass Brier score from row-major probabilities and labels.
        ///
        /// For each row this computes the squared L2 distance between the
        /// probability vector and the one-hot expected label, then averages
        /// over rows. Probabilities must be in `[0, 1]`; labels must be in
        /// `0..class_count`.
        pub inline fn multiclassBrierScoreRowsSliceAs(
            probabilities: []const T,
            expected_labels: []const usize,
            class_count: usize,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "multiclassBrierScoreRowsSliceAs");
            comptime requireFloatLane(U, "multiclassBrierScoreRowsSliceAs");
            if (class_count == 0 or probabilities.len == 0 or probabilities.len % class_count != 0) return null;
            const row_count = probabilities.len / class_count;
            if (expected_labels.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;

                var row_loss: U = 0;
                var class_index: usize = 0;
                while (class_index < class_count) : (class_index += 1) {
                    const probability = probabilities[row * class_count + class_index];
                    if (probability < 0 or probability > 1) return null;
                    const target: U = if (class_index == expected_label) 1 else 0;
                    const diff = @as(U, @floatCast(probability)) - target;
                    row_loss += diff * diff;
                }

                const next = sum + row_loss;
                if (@abs(sum) >= @abs(row_loss)) {
                    correction += (sum - next) + row_loss;
                } else {
                    correction += (row_loss - next) + sum;
                }
                sum = next;
            }

            return (sum + correction) / @as(U, @floatFromInt(row_count));
        }

        /// Sample-weighted mean multiclass Brier score from row-major probabilities and labels.
        ///
        /// `row_weights` contains one sample weight per row. Negative weights
        /// are rejected, zero-weight rows do not contribute, and the result is
        /// the weighted mean of per-row squared one-hot probability distance.
        pub inline fn weightedMulticlassBrierScoreRowsSliceAs(
            probabilities: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "weightedMulticlassBrierScoreRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassBrierScoreRowsSliceAs");
            if (class_count == 0 or probabilities.len == 0 or probabilities.len % class_count != 0) return null;
            const row_count = probabilities.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;

                var row_loss: U = 0;
                var class_index: usize = 0;
                while (class_index < class_count) : (class_index += 1) {
                    const probability = probabilities[row * class_count + class_index];
                    if (probability < 0 or probability > 1) return null;
                    const target: U = if (class_index == expected_label) 1 else 0;
                    const diff = @as(U, @floatCast(probability)) - target;
                    row_loss += diff * diff;
                }

                const value = row_loss * weight_wide;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / weight_sum;
        }

        /// Mean multiclass log loss from row-major probabilities and labels.
        ///
        /// Probabilities must be in `[0, 1]` and are clipped to
        /// `[epsilon, 1 - epsilon]` before taking logs. `probabilities`
        /// contains `row_count * class_count` values and labels must be in
        /// `0..class_count`.
        pub inline fn multiclassLogLossRowsSliceAs(
            probabilities: []const T,
            expected_labels: []const usize,
            class_count: usize,
            comptime U: type,
            epsilon: U,
        ) ?U {
            comptime requireFloatLane(T, "multiclassLogLossRowsSliceAs");
            comptime requireFloatLane(U, "multiclassLogLossRowsSliceAs");
            if (class_count == 0 or probabilities.len == 0 or probabilities.len % class_count != 0) return null;
            if (epsilon < 0 or epsilon >= 0.5) return null;
            const row_count = probabilities.len / class_count;
            if (expected_labels.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const row_probabilities = probabilities[row * class_count ..][0..class_count];
                for (row_probabilities) |probability| {
                    if (probability < 0 or probability > 1) return null;
                }

                const probability = @min(@max(@as(U, @floatCast(row_probabilities[expected_label])), epsilon), 1 - epsilon);
                const value = -@log(probability);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(row_count));
        }

        /// Sample-weighted mean multiclass log loss from row-major probabilities and labels.
        ///
        /// Probabilities must be in `[0, 1]` and are clipped to
        /// `[epsilon, 1 - epsilon]` before taking logs. Negative weights are
        /// rejected and zero-weight rows do not contribute.
        pub inline fn weightedMulticlassLogLossRowsSliceAs(
            probabilities: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
            epsilon: U,
        ) ?U {
            comptime requireFloatLane(T, "weightedMulticlassLogLossRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassLogLossRowsSliceAs");
            if (class_count == 0 or probabilities.len == 0 or probabilities.len % class_count != 0) return null;
            if (epsilon < 0 or epsilon >= 0.5) return null;
            const row_count = probabilities.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;

                const row_probabilities = probabilities[row * class_count ..][0..class_count];
                for (row_probabilities) |probability| {
                    if (probability < 0 or probability > 1) return null;
                }

                const probability = @min(@max(@as(U, @floatCast(row_probabilities[expected_label])), epsilon), 1 - epsilon);
                const value = -@log(probability) * weight_wide;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / weight_sum;
        }

        /// One-vs-rest multiclass ROC AUC from row-major class scores.
        ///
        /// For each class, the class score is compared against all other
        /// labels using the same tie-aware ranking semantics as
        /// `rocAucScoreSliceAs`. Classes without both positive and negative
        /// examples are skipped. The weighted average uses per-class positive
        /// support. Returns null for invalid dimensions, invalid labels,
        /// insufficient scratch, or no valid one-vs-rest class.
        pub inline fn multiclassOvrRocAucRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
        ) ?MulticlassOvrRocAuc(U) {
            comptime requireFloatLane(T, "multiclassOvrRocAucRowsSliceAs");
            comptime requireFloatLane(U, "multiclassOvrRocAucRowsSliceAs");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or scratch_scores.len < row_count or scratch_positive.len < row_count) return null;
            for (expected_labels[0..row_count]) |label| {
                if (label >= class_count) return null;
            }

            var macro_sum: U = 0;
            var valid_class_count: usize = 0;
            var weighted_sum: U = 0;
            var weighted_support: usize = 0;

            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var positive_count: usize = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    scratch_scores[row] = scores[row * class_count + class_index];
                    const positive = expected_labels[row] == class_index;
                    scratch_positive[row] = positive;
                    positive_count += @intFromBool(positive);
                }
                const negative_count = row_count - positive_count;
                if (positive_count == 0 or negative_count == 0) continue;

                var i: usize = 1;
                while (i < row_count) : (i += 1) {
                    var j = i;
                    while (j > 0 and scratch_scores[j] < scratch_scores[j - 1]) : (j -= 1) {
                        std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                        std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    }
                }

                var positive_rank_sum: U = 0;
                i = 0;
                while (i < row_count) {
                    var end = i + 1;
                    while (end < row_count and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                    var tied_positives: usize = 0;
                    var j = i;
                    while (j < end) : (j += 1) {
                        tied_positives += @intFromBool(scratch_positive[j]);
                    }

                    const average_rank = (@as(U, @floatFromInt(i + 1)) + @as(U, @floatFromInt(end))) / 2;
                    positive_rank_sum += @as(U, @floatFromInt(tied_positives)) * average_rank;
                    i = end;
                }

                const positives: U = @floatFromInt(positive_count);
                const negatives: U = @floatFromInt(negative_count);
                const auc = (positive_rank_sum - positives * (positives + 1) / 2) / (positives * negatives);
                macro_sum += auc;
                valid_class_count += 1;
                weighted_sum += auc * positives;
                weighted_support += positive_count;
            }

            if (valid_class_count == 0 or weighted_support == 0) return null;
            return .{
                .macro_auc = macro_sum / @as(U, @floatFromInt(valid_class_count)),
                .weighted_auc = weighted_sum / @as(U, @floatFromInt(weighted_support)),
                .valid_class_count = valid_class_count,
                .weighted_support = weighted_support,
            };
        }

        pub fn WeightedMulticlassOvrRocAuc(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedMulticlassOvrRocAuc");
            return struct {
                macro_auc: U,
                weighted_auc: U,
                valid_class_count: usize,
                weighted_support: U,
            };
        }

        /// Sample-weighted one-vs-rest multiclass ROC AUC from row-major class scores.
        ///
        /// Each row has one sample weight. Classes without positive or
        /// negative weight are skipped; the weighted average uses per-class
        /// positive row-weight support.
        pub inline fn weightedMulticlassOvrRocAucRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
        ) ?WeightedMulticlassOvrRocAuc(U) {
            comptime requireFloatLane(T, "weightedMulticlassOvrRocAucRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassOvrRocAucRowsSliceAs");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count or scratch_scores.len < row_count or scratch_positive.len < row_count or scratch_weights.len < row_count) return null;
            for (expected_labels[0..row_count]) |label| {
                if (label >= class_count) return null;
            }

            var macro_sum: U = 0;
            var weighted_sum: U = 0;
            var weighted_support: U = 0;
            var valid_class_count: usize = 0;

            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var positive_weight: U = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    scratch_scores[row] = scores[row * class_count + class_index];
                    const positive = expected_labels[row] == class_index;
                    scratch_positive[row] = positive;
                    const weight_wide: U = @floatCast(row_weights[row]);
                    if (weight_wide < 0) return null;
                    scratch_weights[row] = weight_wide;
                    if (positive) positive_weight += weight_wide;
                }

                var i: usize = 1;
                while (i < row_count) : (i += 1) {
                    var j = i;
                    while (j > 0 and scratch_scores[j] < scratch_scores[j - 1]) : (j -= 1) {
                        std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                        std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                        std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                    }
                }

                var negative_weight: U = 0;
                row = 0;
                while (row < row_count) : (row += 1) {
                    if (!scratch_positive[row]) negative_weight += scratch_weights[row];
                }
                if (positive_weight == 0 or negative_weight == 0) continue;

                var negative_weight_before: U = 0;
                var weighted_pair_sum: U = 0;
                i = 0;
                while (i < row_count) {
                    var end = i + 1;
                    while (end < row_count and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                    var tied_positive_weight: U = 0;
                    var tied_negative_weight: U = 0;
                    var j = i;
                    while (j < end) : (j += 1) {
                        if (scratch_positive[j]) {
                            tied_positive_weight += scratch_weights[j];
                        } else {
                            tied_negative_weight += scratch_weights[j];
                        }
                    }
                    weighted_pair_sum += tied_positive_weight * (negative_weight_before + tied_negative_weight / 2);
                    negative_weight_before += tied_negative_weight;
                    i = end;
                }
                const auc = weighted_pair_sum / (positive_weight * negative_weight);
                macro_sum += auc;
                weighted_sum += auc * positive_weight;
                weighted_support += positive_weight;
                valid_class_count += 1;
            }

            if (valid_class_count == 0 or weighted_support == 0) return null;
            return .{
                .macro_auc = macro_sum / @as(U, @floatFromInt(valid_class_count)),
                .weighted_auc = weighted_sum / weighted_support,
                .valid_class_count = valid_class_count,
                .weighted_support = weighted_support,
            };
        }

        pub fn MulticlassOvrAveragePrecision(comptime U: type) type {
            comptime requireFloatLane(U, "MulticlassOvrAveragePrecision");
            return struct {
                macro_average_precision: U,
                weighted_average_precision: U,
                valid_class_count: usize,
                weighted_support: usize,
            };
        }

        /// One-vs-rest multiclass average precision from row-major class scores.
        ///
        /// For each class, the class score is ranked against all other labels
        /// using the same tie-aware step-wise precision/recall semantics as
        /// `averagePrecisionScoreSliceAs`. Classes without positive examples
        /// are skipped. The weighted average uses per-class positive support.
        /// Returns null for invalid dimensions, invalid labels, insufficient
        /// scratch, or no class with positive support.
        pub inline fn multiclassOvrAveragePrecisionRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
        ) ?MulticlassOvrAveragePrecision(U) {
            comptime requireFloatLane(T, "multiclassOvrAveragePrecisionRowsSliceAs");
            comptime requireFloatLane(U, "multiclassOvrAveragePrecisionRowsSliceAs");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or scratch_scores.len < row_count or scratch_positive.len < row_count) return null;
            for (expected_labels[0..row_count]) |label| {
                if (label >= class_count) return null;
            }

            var macro_sum: U = 0;
            var valid_class_count: usize = 0;
            var weighted_sum: U = 0;
            var weighted_support: usize = 0;

            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var positive_count: usize = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    scratch_scores[row] = scores[row * class_count + class_index];
                    const positive = expected_labels[row] == class_index;
                    scratch_positive[row] = positive;
                    positive_count += @intFromBool(positive);
                }
                if (positive_count == 0) continue;

                var i: usize = 1;
                while (i < row_count) : (i += 1) {
                    var j = i;
                    while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                        std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                        std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    }
                }

                const positives: U = @floatFromInt(positive_count);
                var true_positive: usize = 0;
                var false_positive: usize = 0;
                var previous_recall: U = 0;
                var average_precision: U = 0;
                i = 0;
                while (i < row_count) {
                    var end = i + 1;
                    while (end < row_count and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                    var j = i;
                    while (j < end) : (j += 1) {
                        if (scratch_positive[j]) {
                            true_positive += 1;
                        } else {
                            false_positive += 1;
                        }
                    }

                    const recall = @as(U, @floatFromInt(true_positive)) / positives;
                    const precision = @as(U, @floatFromInt(true_positive)) / @as(U, @floatFromInt(true_positive + false_positive));
                    average_precision += (recall - previous_recall) * precision;
                    previous_recall = recall;
                    i = end;
                }

                macro_sum += average_precision;
                valid_class_count += 1;
                weighted_sum += average_precision * positives;
                weighted_support += positive_count;
            }

            if (valid_class_count == 0 or weighted_support == 0) return null;
            return .{
                .macro_average_precision = macro_sum / @as(U, @floatFromInt(valid_class_count)),
                .weighted_average_precision = weighted_sum / @as(U, @floatFromInt(weighted_support)),
                .valid_class_count = valid_class_count,
                .weighted_support = weighted_support,
            };
        }

        pub fn WeightedMulticlassOvrAveragePrecision(comptime U: type) type {
            comptime requireFloatLane(U, "WeightedMulticlassOvrAveragePrecision");
            return struct {
                macro_average_precision: U,
                weighted_average_precision: U,
                valid_class_count: usize,
                weighted_support: U,
            };
        }

        /// Sample-weighted one-vs-rest multiclass average precision from row-major class scores.
        ///
        /// Uses weighted precision/recall semantics for each one-vs-rest
        /// class. Classes without positive weight are skipped; the weighted
        /// average uses per-class positive row-weight support.
        pub inline fn weightedMulticlassOvrAveragePrecisionRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
        ) ?WeightedMulticlassOvrAveragePrecision(U) {
            comptime requireFloatLane(T, "weightedMulticlassOvrAveragePrecisionRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassOvrAveragePrecisionRowsSliceAs");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count or scratch_scores.len < row_count or scratch_positive.len < row_count or scratch_weights.len < row_count) return null;
            for (expected_labels[0..row_count]) |label| {
                if (label >= class_count) return null;
            }

            var macro_sum: U = 0;
            var weighted_sum: U = 0;
            var weighted_support: U = 0;
            var valid_class_count: usize = 0;

            var class_index: usize = 0;
            while (class_index < class_count) : (class_index += 1) {
                var positive_weight: U = 0;
                var row: usize = 0;
                while (row < row_count) : (row += 1) {
                    scratch_scores[row] = scores[row * class_count + class_index];
                    const positive = expected_labels[row] == class_index;
                    scratch_positive[row] = positive;
                    const weight_wide: U = @floatCast(row_weights[row]);
                    if (weight_wide < 0) return null;
                    scratch_weights[row] = weight_wide;
                    if (positive) positive_weight += weight_wide;
                }
                if (positive_weight == 0) continue;

                var i: usize = 1;
                while (i < row_count) : (i += 1) {
                    var j = i;
                    while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                        std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                        std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                        std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                    }
                }

                var true_positive_weight: U = 0;
                var false_positive_weight: U = 0;
                var previous_recall: U = 0;
                var average_precision: U = 0;
                i = 0;
                while (i < row_count) {
                    var end = i + 1;
                    while (end < row_count and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                    var j = i;
                    while (j < end) : (j += 1) {
                        if (scratch_positive[j]) {
                            true_positive_weight += scratch_weights[j];
                        } else {
                            false_positive_weight += scratch_weights[j];
                        }
                    }

                    const recall = true_positive_weight / positive_weight;
                    const denominator = true_positive_weight + false_positive_weight;
                    if (denominator > 0) {
                        const precision = true_positive_weight / denominator;
                        average_precision += (recall - previous_recall) * precision;
                    }
                    previous_recall = recall;
                    i = end;
                }

                macro_sum += average_precision;
                weighted_sum += average_precision * positive_weight;
                weighted_support += positive_weight;
                valid_class_count += 1;
            }

            if (valid_class_count == 0 or weighted_support == 0) return null;
            return .{
                .macro_average_precision = macro_sum / @as(U, @floatFromInt(valid_class_count)),
                .weighted_average_precision = weighted_sum / weighted_support,
                .valid_class_count = valid_class_count,
                .weighted_support = weighted_support,
            };
        }

        /// Writes argmax class indexes for row-major score/logit rows.
        ///
        /// `scores` contains `row_count * class_count` scores. Ties keep the
        /// earliest class index, matching `maxSliceIndex`. Returns the number
        /// of labels written, or null for invalid dimensions or insufficient
        /// output space.
        pub inline fn argmaxRowsSlice(scores: []const T, class_count: usize, output_labels: []usize) ?usize {
            comptime requireFloatLane(T, "argmaxRowsSlice");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (output_labels.len < row_count) return null;

            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const row_scores = scores[row * class_count ..][0..class_count];
                output_labels[row] = maxSliceIndex(row_scores).?;
            }
            return row_count;
        }

        /// Builds a multiclass confusion matrix directly from row-major scores.
        ///
        /// Predicted labels are the row-wise argmax of `scores`; expected
        /// labels must be in `0..class_count`. This fuses a common logits →
        /// predicted-labels → confusion-matrix pipeline without requiring the
        /// caller to materialize intermediate label storage.
        pub inline fn multiclassConfusionMatrixFromScoreRowsSlice(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            output_counts: []usize,
        ) ?usize {
            comptime requireFloatLane(T, "multiclassConfusionMatrixFromScoreRowsSlice");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (output_counts.len < matrix_len) return null;

            @memset(output_counts[0..matrix_len], 0);
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const predicted_label = maxSliceIndex(scores[row * class_count ..][0..class_count]).?;
                output_counts[expected_label * class_count + predicted_label] += 1;
            }
            return row_count;
        }

        /// Builds a multiclass confusion matrix from row-major scores and
        /// immediately computes the derived multiclass metrics.
        ///
        /// Predicted labels are the row-wise argmax of `scores`; this fuses the
        /// common score-row → argmax → confusion → metrics pipeline without
        /// requiring callers to allocate intermediate label storage.
        pub inline fn multiclassMetricsFromScoreRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            output_counts: []usize,
            comptime U: type,
        ) ?MulticlassMetrics(U) {
            comptime requireFloatLane(T, "multiclassMetricsFromScoreRowsSliceAs");
            comptime requireFloatLane(U, "multiclassMetricsFromScoreRowsSliceAs");
            _ = multiclassConfusionMatrixFromScoreRowsSlice(scores, expected_labels, class_count, output_counts) orelse return null;
            return Vec(usize, lanes).multiclassMetricsFromConfusionMatrixAs(output_counts, class_count, U);
        }

        /// Builds a sample-weighted multiclass confusion matrix from row-major
        /// scores and immediately computes the derived weighted metrics.
        pub inline fn weightedMulticlassMetricsFromScoreRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
            scratch_confusion_weights: []U,
        ) ?WeightedMulticlassMetrics(U) {
            comptime requireFloatLane(T, "weightedMulticlassMetricsFromScoreRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassMetricsFromScoreRowsSliceAs");
            _ = weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(scores, expected_labels, row_weights, class_count, U, scratch_confusion_weights) orelse return null;
            return weightedMulticlassMetricsFromConfusionMatrixAs(U, scratch_confusion_weights, class_count);
        }

        /// Builds a sample-weighted multiclass confusion matrix from row-major scores.
        ///
        /// Predicted labels are the row-wise argmax of `scores`;
        /// `row_weights` contains one sample weight per row. Negative weights
        /// are rejected and zero-weight rows do not contribute. The output
        /// matrix stores weighted counts as `U` values and the return value is
        /// total nonzero sample weight.
        pub inline fn weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
            output_weights: []U,
        ) ?U {
            comptime requireFloatLane(T, "weightedMulticlassConfusionMatrixFromScoreRowsSliceAs");
            comptime requireFloatLane(U, "weightedMulticlassConfusionMatrixFromScoreRowsSliceAs");
            if (class_count == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count) return null;
            const matrix_len = std.math.mul(usize, class_count, class_count) catch return null;
            if (output_weights.len < matrix_len) return null;

            @memset(output_weights[0..matrix_len], 0);
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const predicted_label = maxSliceIndex(scores[row * class_count ..][0..class_count]).?;
                output_weights[expected_label * class_count + predicted_label] += weight_wide;
                total_weight += weight_wide;
            }
            if (total_weight == 0) return null;
            return total_weight;
        }

        /// Writes whether each row's expected label appears in that row's top-k scores.
        ///
        /// `scores` contains `row_count * class_count` scores, one row per
        /// example. `output_hits[row]` is true when `expected_labels[row]` is
        /// present in the row's largest `min(k, class_count)` scores. Scratch
        /// buffers must have room for one row of scores and indexes; returns
        /// null for invalid dimensions, empty inputs, k=0, or out-of-range
        /// labels.
        pub inline fn topKHitsRowsSlice(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            k: usize,
            output_hits: []bool,
            scratch_scores: []T,
            scratch_indexes: []usize,
            scratch_top_indexes: []usize,
        ) ?usize {
            comptime requireFloatLane(T, "topKHitsRowsSlice");
            if (class_count == 0 or k == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or output_hits.len < row_count) return null;
            const top_count = @min(k, class_count);
            if (scratch_scores.len < class_count or scratch_indexes.len < class_count or scratch_top_indexes.len < top_count) return null;

            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const row_scores = scores[row * class_count ..][0..class_count];
                _ = topKSliceIndexesDesc(row_scores, scratch_scores, scratch_indexes, scratch_top_indexes, top_count);
                var hit = false;
                var top_index: usize = 0;
                while (top_index < top_count) : (top_index += 1) {
                    if (scratch_top_indexes[top_index] == expected_label) {
                        hit = true;
                        break;
                    }
                }
                output_hits[row] = hit;
            }
            return row_count;
        }

        /// Counts rows whose expected label appears in that row's top-k scores.
        pub inline fn topKHitCountRowsSlice(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            k: usize,
            scratch_scores: []T,
            scratch_indexes: []usize,
            scratch_top_indexes: []usize,
        ) ?usize {
            comptime requireFloatLane(T, "topKHitCountRowsSlice");
            if (class_count == 0 or k == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count) return null;
            const top_count = @min(k, class_count);
            if (scratch_scores.len < class_count or scratch_indexes.len < class_count or scratch_top_indexes.len < top_count) return null;

            var hits: usize = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const row_scores = scores[row * class_count ..][0..class_count];
                _ = topKSliceIndexesDesc(row_scores, scratch_scores, scratch_indexes, scratch_top_indexes, top_count);
                var top_index: usize = 0;
                while (top_index < top_count) : (top_index += 1) {
                    if (scratch_top_indexes[top_index] == expected_label) {
                        hits += 1;
                        break;
                    }
                }
            }
            return hits;
        }

        /// Computes top-k accuracy from row-major class scores.
        ///
        /// `scores` contains `row_count * class_count` scores, one row per
        /// example. `expected_labels[row]` must be in `0..class_count`.
        /// Scratch buffers must have room for one row of scores and indexes;
        /// `scratch_top_indexes` must have room for `min(k, class_count)`
        /// indexes. Returns null for invalid dimensions, empty inputs, k=0, or
        /// out-of-range labels.
        pub inline fn topKAccuracyRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            class_count: usize,
            k: usize,
            scratch_scores: []T,
            scratch_indexes: []usize,
            scratch_top_indexes: []usize,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "topKAccuracyRowsSliceAs");
            comptime requireFloatLane(U, "topKAccuracyRowsSliceAs");
            if (class_count == 0 or k == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count) return null;
            const top_count = @min(k, class_count);
            if (scratch_scores.len < class_count or scratch_indexes.len < class_count or scratch_top_indexes.len < top_count) return null;

            const hits = topKHitCountRowsSlice(scores, expected_labels, class_count, k, scratch_scores, scratch_indexes, scratch_top_indexes) orelse return null;
            return @as(U, @floatFromInt(hits)) / @as(U, @floatFromInt(row_count));
        }

        /// Sample-weighted top-k accuracy from row-major class scores.
        ///
        /// `row_weights` contains one sample weight per row. Negative weights
        /// are rejected, zero-weight rows do not contribute, and the result is
        /// the weighted fraction of rows whose expected label is present in
        /// the row's largest `min(k, class_count)` scores.
        pub inline fn weightedTopKAccuracyRowsSliceAs(
            scores: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            k: usize,
            scratch_scores: []T,
            scratch_indexes: []usize,
            scratch_top_indexes: []usize,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "weightedTopKAccuracyRowsSliceAs");
            comptime requireFloatLane(U, "weightedTopKAccuracyRowsSliceAs");
            if (class_count == 0 or k == 0 or scores.len == 0 or scores.len % class_count != 0) return null;
            const row_count = scores.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count) return null;
            const top_count = @min(k, class_count);
            if (scratch_scores.len < class_count or scratch_indexes.len < class_count or scratch_top_indexes.len < top_count) return null;

            var hit_weight: U = 0;
            var total_weight: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const row_scores = scores[row * class_count ..][0..class_count];
                _ = topKSliceIndexesDesc(row_scores, scratch_scores, scratch_indexes, scratch_top_indexes, top_count);
                var hit = false;
                var top_index: usize = 0;
                while (top_index < top_count) : (top_index += 1) {
                    if (scratch_top_indexes[top_index] == expected_label) {
                        hit = true;
                        break;
                    }
                }
                if (hit) hit_weight += weight_wide;
                total_weight += weight_wide;
            }
            if (total_weight == 0) return null;
            return hit_weight / total_weight;
        }

        /// Fused binary classification confusion-count pass from continuous
        /// prediction scores and boolean ground-truth labels.
        ///
        /// Scores greater than or equal to `threshold` are predicted positive.
        pub inline fn binaryClassificationCountsFromScoreThresholdSlice(scores: []const T, expected_positive: []const bool, threshold: T) ?BinaryClassificationCounts {
            comptime requireFloatLane(T, "binaryClassificationCountsFromScoreThresholdSlice");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            var counts: BinaryClassificationCounts = .{
                .true_positive = 0,
                .false_positive = 0,
                .true_negative = 0,
                .false_negative = 0,
            };

            const threshold_v = splat(threshold);
            var i: usize = 0;
            while (i + lanes <= scores.len) : (i += lanes) {
                var expected_flags: [lanes]bool = undefined;
                inline for (0..lanes) |lane_index| expected_flags[lane_index] = expected_positive[i + lane_index];
                const expected_mask = MaskType.fromArray(expected_flags);
                const predicted_mask = load(scores[i..]).ge(threshold_v);
                const expected_negative = expected_mask.not();
                const predicted_negative = predicted_mask.not();
                counts.true_positive += @as(usize, @intCast(expected_mask.bitAnd(predicted_mask).count()));
                counts.false_positive += @as(usize, @intCast(expected_negative.bitAnd(predicted_mask).count()));
                counts.true_negative += @as(usize, @intCast(expected_negative.bitAnd(predicted_negative).count()));
                counts.false_negative += @as(usize, @intCast(expected_mask.bitAnd(predicted_negative).count()));
            }
            while (i < scores.len) : (i += 1) {
                const expected = expected_positive[i];
                const predicted = scores[i] >= threshold;
                if (expected) {
                    if (predicted) {
                        counts.true_positive += 1;
                    } else {
                        counts.false_negative += 1;
                    }
                } else if (predicted) {
                    counts.false_positive += 1;
                } else {
                    counts.true_negative += 1;
                }
            }
            return counts;
        }

        /// Binary classification metrics from continuous scores and a decision
        /// threshold. Scores greater than or equal to `threshold` are predicted
        /// positive.
        pub inline fn binaryClassificationMetricsFromScoreThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            threshold: T,
            comptime U: type,
        ) ?BinaryClassificationMetrics(U) {
            comptime requireFloatLane(U, "binaryClassificationMetricsFromScoreThresholdSliceAs");
            const counts = binaryClassificationCountsFromScoreThresholdSlice(scores, expected_positive, threshold) orelse return null;
            return binaryClassificationMetricsFromCountsAs(counts, U);
        }

        /// Sample-weighted binary classification confusion counts from scores.
        ///
        /// Scores greater than or equal to `threshold` are predicted positive.
        /// Negative weights are rejected; zero-weight samples do not contribute,
        /// and a zero total weight returns null. This exposes the weighted
        /// confusion-count pass directly for Zig pipelines that want to reuse
        /// counts across custom metrics.
        pub inline fn weightedBinaryClassificationCountsFromScoreThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            threshold: T,
            comptime U: type,
        ) ?WeightedBinaryClassificationCounts(U) {
            comptime requireFloatLane(T, "weightedBinaryClassificationCountsFromScoreThresholdSliceAs");
            comptime requireFloatLane(U, "weightedBinaryClassificationCountsFromScoreThresholdSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            var counts: WeightedBinaryClassificationCounts(U) = .{
                .true_positive = 0,
                .false_positive = 0,
                .true_negative = 0,
                .false_negative = 0,
            };
            var total_weight: U = 0;
            for (scores, expected_positive[0..scores.len], weights[0..scores.len]) |score, expected, weight| {
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                total_weight += weight_wide;
                const predicted = score >= threshold;
                if (expected) {
                    if (predicted) {
                        counts.true_positive += weight_wide;
                    } else {
                        counts.false_negative += weight_wide;
                    }
                } else if (predicted) {
                    counts.false_positive += weight_wide;
                } else {
                    counts.true_negative += weight_wide;
                }
            }
            if (total_weight == 0) return null;
            return counts;
        }

        /// Sample-weighted binary classification metrics from scores and labels.
        ///
        /// Scores greater than or equal to `threshold` are predicted positive.
        /// Negative weights are rejected; zero weights do not contribute.
        pub inline fn weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            threshold: T,
            comptime U: type,
        ) ?WeightedBinaryClassificationMetrics(U) {
            comptime requireFloatLane(T, "weightedBinaryClassificationMetricsFromScoreThresholdSliceAs");
            comptime requireFloatLane(U, "weightedBinaryClassificationMetricsFromScoreThresholdSliceAs");
            const counts = weightedBinaryClassificationCountsFromScoreThresholdSliceAs(scores, expected_positive, weights, threshold, U) orelse return null;
            return weightedBinaryClassificationMetricsFromCountsAs(U, counts);
        }

        /// Evaluates a table of binary classification metrics for candidate thresholds.
        ///
        /// Writes one `BinaryThresholdSelection(U)` per candidate threshold to
        /// `output` and returns the number written. This is a Zig-style
        /// threshold-sweep helper for ML pipelines that want all candidate
        /// metrics, not only the best F1 threshold.
        pub inline fn thresholdSweepSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            thresholds: []const T,
            comptime U: type,
            output: []BinaryThresholdSelection(U),
        ) ?usize {
            comptime requireFloatLane(T, "thresholdSweepSliceAs");
            comptime requireFloatLane(U, "thresholdSweepSliceAs");
            if (thresholds.len == 0 or output.len < thresholds.len) return null;
            for (thresholds, output[0..thresholds.len]) |threshold, *dest| {
                const metrics = binaryClassificationMetricsFromScoreThresholdSliceAs(scores, expected_positive, threshold, U) orelse return null;
                dest.* = .{ .threshold = threshold, .metrics = metrics };
            }
            return thresholds.len;
        }

        /// Evaluates sample-weighted binary metrics for candidate thresholds.
        ///
        /// Writes one `WeightedBinaryThresholdSelection(U)` per candidate
        /// threshold to `output` and returns the number written.
        pub inline fn weightedThresholdSweepSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            thresholds: []const T,
            comptime U: type,
            output: []WeightedBinaryThresholdSelection(U),
        ) ?usize {
            comptime requireFloatLane(T, "weightedThresholdSweepSliceAs");
            comptime requireFloatLane(U, "weightedThresholdSweepSliceAs");
            if (thresholds.len == 0 or output.len < thresholds.len) return null;
            for (thresholds, output[0..thresholds.len]) |threshold, *dest| {
                const metrics = weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(scores, expected_positive, weights, threshold, U) orelse return null;
                dest.* = .{ .threshold = threshold, .metrics = metrics };
            }
            return thresholds.len;
        }

        /// Selects the threshold with the highest F1 score from a candidate
        /// threshold slice. Ties keep the earliest threshold.
        pub inline fn bestF1ThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            thresholds: []const T,
            comptime U: type,
        ) ?BinaryThresholdSelection(U) {
            comptime requireFloatLane(T, "bestF1ThresholdSliceAs");
            comptime requireFloatLane(U, "bestF1ThresholdSliceAs");
            if (thresholds.len == 0) return null;
            var best: ?BinaryThresholdSelection(U) = null;
            for (thresholds) |threshold| {
                const metrics = binaryClassificationMetricsFromScoreThresholdSliceAs(scores, expected_positive, threshold, U) orelse return null;
                const f1 = metrics.f1_score orelse continue;
                if (best == null or f1 > best.?.metrics.f1_score.?) {
                    best = .{ .threshold = threshold, .metrics = metrics };
                }
            }
            return best;
        }

        /// Selects the sample-weighted threshold with the highest F1 score.
        ///
        /// Ties keep the earliest threshold.
        pub inline fn bestWeightedF1ThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            thresholds: []const T,
            comptime U: type,
        ) ?WeightedBinaryThresholdSelection(U) {
            comptime requireFloatLane(T, "bestWeightedF1ThresholdSliceAs");
            comptime requireFloatLane(U, "bestWeightedF1ThresholdSliceAs");
            if (thresholds.len == 0) return null;
            var best: ?WeightedBinaryThresholdSelection(U) = null;
            for (thresholds) |threshold| {
                const metrics = weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(scores, expected_positive, weights, threshold, U) orelse return null;
                const f1 = metrics.f1_score orelse continue;
                if (best == null or f1 > best.?.metrics.f1_score.?) {
                    best = .{ .threshold = threshold, .metrics = metrics };
                }
            }
            return best;
        }

        /// Selects the threshold with the highest balanced accuracy.
        ///
        /// This is equivalent to maximizing Youden's J statistic when both
        /// sensitivity and specificity are defined. Ties keep the earliest
        /// threshold.
        pub inline fn bestBalancedAccuracyThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            thresholds: []const T,
            comptime U: type,
        ) ?BinaryThresholdSelection(U) {
            comptime requireFloatLane(T, "bestBalancedAccuracyThresholdSliceAs");
            comptime requireFloatLane(U, "bestBalancedAccuracyThresholdSliceAs");
            if (thresholds.len == 0) return null;
            var best: ?BinaryThresholdSelection(U) = null;
            for (thresholds) |threshold| {
                const metrics = binaryClassificationMetricsFromScoreThresholdSliceAs(scores, expected_positive, threshold, U) orelse return null;
                const balanced = metrics.balanced_accuracy orelse continue;
                if (best == null or balanced > best.?.metrics.balanced_accuracy.?) {
                    best = .{ .threshold = threshold, .metrics = metrics };
                }
            }
            return best;
        }

        /// Selects the sample-weighted threshold with the highest balanced accuracy.
        ///
        /// Ties keep the earliest threshold.
        pub inline fn bestWeightedBalancedAccuracyThresholdSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            thresholds: []const T,
            comptime U: type,
        ) ?WeightedBinaryThresholdSelection(U) {
            comptime requireFloatLane(T, "bestWeightedBalancedAccuracyThresholdSliceAs");
            comptime requireFloatLane(U, "bestWeightedBalancedAccuracyThresholdSliceAs");
            if (thresholds.len == 0) return null;
            var best: ?WeightedBinaryThresholdSelection(U) = null;
            for (thresholds) |threshold| {
                const metrics = weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(scores, expected_positive, weights, threshold, U) orelse return null;
                const balanced = metrics.balanced_accuracy orelse continue;
                if (best == null or balanced > best.?.metrics.balanced_accuracy.?) {
                    best = .{ .threshold = threshold, .metrics = metrics };
                }
            }
            return best;
        }

        /// Precision/recall curve points for continuous scores and boolean labels.
        ///
        /// Scores are sorted descending, tied scores are processed as one group,
        /// and one point is written for each distinct score threshold. Scratch
        /// buffers must each have room for `scores.len` entries.
        pub inline fn precisionRecallCurveSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
            output: []BinaryPrecisionRecallPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "precisionRecallCurveSliceAs");
            comptime requireFloatLane(U, "precisionRecallCurveSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                }
            }

            var positive_count: usize = 0;
            for (scratch_positive[0..scores.len]) |is_positive| {
                positive_count += @intFromBool(is_positive);
            }
            if (positive_count == 0) return null;

            const positives: U = @floatFromInt(positive_count);
            var true_positive: usize = 0;
            var false_positive: usize = 0;
            var output_count: usize = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        true_positive += 1;
                    } else {
                        false_positive += 1;
                    }
                }

                if (output_count >= output.len) return null;
                const predicted_positive = true_positive + false_positive;
                output[output_count] = .{
                    .threshold = scratch_scores[i],
                    .true_positive = true_positive,
                    .false_positive = false_positive,
                    .precision = @as(U, @floatFromInt(true_positive)) / @as(U, @floatFromInt(predicted_positive)),
                    .recall = @as(U, @floatFromInt(true_positive)) / positives,
                };
                output_count += 1;
                i = end;
            }
            return output_count;
        }

        /// Sample-weighted precision/recall curve points.
        ///
        /// Negative weights are rejected; zero-weight tied groups do not emit a
        /// point because they do not change weighted precision or recall.
        pub inline fn weightedPrecisionRecallCurveSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
            output: []WeightedBinaryPrecisionRecallPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "weightedPrecisionRecallCurveSliceAs");
            comptime requireFloatLane(U, "weightedPrecisionRecallCurveSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);
            std.debug.assert(scratch_weights.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);
            for (weights[0..scores.len], scratch_weights[0..scores.len]) |weight, *dest| {
                dest.* = @floatCast(weight);
                if (dest.* < 0) return null;
            }

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                }
            }

            var positive_weight: U = 0;
            for (scratch_positive[0..scores.len], scratch_weights[0..scores.len]) |is_positive, weight| {
                if (is_positive) positive_weight += weight;
            }
            if (positive_weight == 0) return null;

            var true_positive_weight: U = 0;
            var false_positive_weight: U = 0;
            var output_count: usize = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var tied_positive_weight: U = 0;
                var tied_negative_weight: U = 0;
                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        tied_positive_weight += scratch_weights[j];
                    } else {
                        tied_negative_weight += scratch_weights[j];
                    }
                }
                if (tied_positive_weight == 0 and tied_negative_weight == 0) {
                    i = end;
                    continue;
                }

                true_positive_weight += tied_positive_weight;
                false_positive_weight += tied_negative_weight;
                if (output_count >= output.len) return null;
                const predicted_positive_weight = true_positive_weight + false_positive_weight;
                output[output_count] = .{
                    .threshold = scratch_scores[i],
                    .true_positive = true_positive_weight,
                    .false_positive = false_positive_weight,
                    .precision = true_positive_weight / predicted_positive_weight,
                    .recall = true_positive_weight / positive_weight,
                };
                output_count += 1;
                i = end;
            }
            return output_count;
        }

        /// ROC curve points for continuous scores and boolean labels.
        ///
        /// Scores are sorted descending, tied scores are processed as one group,
        /// and one point is written for each distinct score threshold. The curve
        /// omits the implicit (0, 0) origin; callers can prepend it if desired.
        pub inline fn rocCurveSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
            output: []BinaryRocPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "rocCurveSliceAs");
            comptime requireFloatLane(U, "rocCurveSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                }
            }

            var positive_count: usize = 0;
            for (scratch_positive[0..scores.len]) |is_positive| {
                positive_count += @intFromBool(is_positive);
            }
            const negative_count = scores.len - positive_count;
            if (positive_count == 0 or negative_count == 0) return null;

            const positives: U = @floatFromInt(positive_count);
            const negatives: U = @floatFromInt(negative_count);
            var true_positive: usize = 0;
            var false_positive: usize = 0;
            var output_count: usize = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        true_positive += 1;
                    } else {
                        false_positive += 1;
                    }
                }

                if (output_count >= output.len) return null;
                output[output_count] = .{
                    .threshold = scratch_scores[i],
                    .true_positive = true_positive,
                    .false_positive = false_positive,
                    .true_positive_rate = @as(U, @floatFromInt(true_positive)) / positives,
                    .false_positive_rate = @as(U, @floatFromInt(false_positive)) / negatives,
                };
                output_count += 1;
                i = end;
            }
            return output_count;
        }

        /// Sample-weighted ROC curve points for continuous scores and labels.
        ///
        /// Negative weights are rejected; zero-weight tied groups do not emit a
        /// point because they do not change weighted true/false positive rates.
        pub inline fn weightedRocCurveSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
            output: []WeightedBinaryRocPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "weightedRocCurveSliceAs");
            comptime requireFloatLane(U, "weightedRocCurveSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);
            std.debug.assert(scratch_weights.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);
            for (weights[0..scores.len], scratch_weights[0..scores.len]) |weight, *dest| {
                dest.* = @floatCast(weight);
                if (dest.* < 0) return null;
            }

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                }
            }

            var positive_weight: U = 0;
            var negative_weight: U = 0;
            for (scratch_positive[0..scores.len], scratch_weights[0..scores.len]) |is_positive, weight| {
                if (is_positive) {
                    positive_weight += weight;
                } else {
                    negative_weight += weight;
                }
            }
            if (positive_weight == 0 or negative_weight == 0) return null;

            var true_positive_weight: U = 0;
            var false_positive_weight: U = 0;
            var output_count: usize = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var tied_positive_weight: U = 0;
                var tied_negative_weight: U = 0;
                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        tied_positive_weight += scratch_weights[j];
                    } else {
                        tied_negative_weight += scratch_weights[j];
                    }
                }
                if (tied_positive_weight == 0 and tied_negative_weight == 0) {
                    i = end;
                    continue;
                }

                true_positive_weight += tied_positive_weight;
                false_positive_weight += tied_negative_weight;
                if (output_count >= output.len) return null;
                output[output_count] = .{
                    .threshold = scratch_scores[i],
                    .true_positive = true_positive_weight,
                    .false_positive = false_positive_weight,
                    .true_positive_rate = true_positive_weight / positive_weight,
                    .false_positive_rate = false_positive_weight / negative_weight,
                };
                output_count += 1;
                i = end;
            }
            return output_count;
        }

        /// Cumulative gain and lift curve points for scored binary labels.
        ///
        /// Scores are sorted descending and tied scores are processed as one
        /// selected group. One point is written per distinct score threshold.
        pub inline fn gainLiftCurveSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
            output: []BinaryGainLiftPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "gainLiftCurveSliceAs");
            comptime requireFloatLane(U, "gainLiftCurveSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                }
            }

            var positive_count: usize = 0;
            for (scratch_positive[0..scores.len]) |is_positive| {
                positive_count += @intFromBool(is_positive);
            }
            if (positive_count == 0) return null;

            const positives: U = @floatFromInt(positive_count);
            const row_count: U = @floatFromInt(scores.len);
            var selected_count: usize = 0;
            var true_positive: usize = 0;
            var output_count: usize = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var j = i;
                while (j < end) : (j += 1) {
                    selected_count += 1;
                    true_positive += @intFromBool(scratch_positive[j]);
                }

                if (output_count >= output.len) return null;
                const selection_rate = @as(U, @floatFromInt(selected_count)) / row_count;
                const cumulative_gain = @as(U, @floatFromInt(true_positive)) / positives;
                output[output_count] = .{
                    .threshold = scratch_scores[i],
                    .selected_count = selected_count,
                    .true_positive = true_positive,
                    .selection_rate = selection_rate,
                    .cumulative_gain = cumulative_gain,
                    .lift = cumulative_gain / selection_rate,
                };
                output_count += 1;
                i = end;
            }
            return output_count;
        }

        /// Sample-weighted cumulative gain and lift curve points.
        ///
        /// Negative weights are rejected. Zero-weight tied groups do not emit a
        /// point because they do not change weighted selection or gain.
        pub inline fn weightedGainLiftCurveSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
            output: []WeightedBinaryGainLiftPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "weightedGainLiftCurveSliceAs");
            comptime requireFloatLane(U, "weightedGainLiftCurveSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);
            std.debug.assert(scratch_weights.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);
            for (weights[0..scores.len], scratch_weights[0..scores.len]) |weight, *dest| {
                dest.* = @floatCast(weight);
                if (dest.* < 0) return null;
            }

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                }
            }

            var positive_weight: U = 0;
            var total_weight: U = 0;
            for (scratch_positive[0..scores.len], scratch_weights[0..scores.len]) |is_positive, weight| {
                total_weight += weight;
                if (is_positive) positive_weight += weight;
            }
            if (positive_weight == 0 or total_weight == 0) return null;

            var selected_weight: U = 0;
            var true_positive_weight: U = 0;
            var output_count: usize = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var tied_weight: U = 0;
                var tied_positive_weight: U = 0;
                var j = i;
                while (j < end) : (j += 1) {
                    tied_weight += scratch_weights[j];
                    if (scratch_positive[j]) tied_positive_weight += scratch_weights[j];
                }
                if (tied_weight == 0) {
                    i = end;
                    continue;
                }

                selected_weight += tied_weight;
                true_positive_weight += tied_positive_weight;
                if (output_count >= output.len) return null;
                const selection_rate = selected_weight / total_weight;
                const cumulative_gain = true_positive_weight / positive_weight;
                output[output_count] = .{
                    .threshold = scratch_scores[i],
                    .selected_weight = selected_weight,
                    .true_positive = true_positive_weight,
                    .selection_rate = selection_rate,
                    .cumulative_gain = cumulative_gain,
                    .lift = cumulative_gain / selection_rate,
                };
                output_count += 1;
                i = end;
            }
            return output_count;
        }

        /// Kolmogorov-Smirnov statistic for scored binary labels.
        ///
        /// Scores are sorted descending and tied scores are processed as one
        /// threshold group. Returns the maximum `TPR - FPR` point.
        pub inline fn kolmogorovSmirnovScoreSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
        ) ?BinaryKolmogorovSmirnov(U) {
            comptime requireFloatLane(T, "kolmogorovSmirnovScoreSliceAs");
            comptime requireFloatLane(U, "kolmogorovSmirnovScoreSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                }
            }

            var positive_count: usize = 0;
            for (scratch_positive[0..scores.len]) |is_positive| {
                positive_count += @intFromBool(is_positive);
            }
            const negative_count = scores.len - positive_count;
            if (positive_count == 0 or negative_count == 0) return null;

            const positives: U = @floatFromInt(positive_count);
            const negatives: U = @floatFromInt(negative_count);
            var true_positive: usize = 0;
            var false_positive: usize = 0;
            var best: ?BinaryKolmogorovSmirnov(U) = null;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        true_positive += 1;
                    } else {
                        false_positive += 1;
                    }
                }

                const tpr = @as(U, @floatFromInt(true_positive)) / positives;
                const fpr = @as(U, @floatFromInt(false_positive)) / negatives;
                const statistic = tpr - fpr;
                if (best == null or statistic > best.?.statistic) {
                    best = .{
                        .statistic = statistic,
                        .threshold = scratch_scores[i],
                        .true_positive_rate = tpr,
                        .false_positive_rate = fpr,
                    };
                }
                i = end;
            }
            return best;
        }

        /// Sample-weighted Kolmogorov-Smirnov statistic for scored binary labels.
        ///
        /// Negative weights are rejected; zero-weight tied groups do not change
        /// the statistic. Returns the maximum weighted `TPR - FPR` point.
        pub inline fn weightedKolmogorovSmirnovScoreSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
        ) ?BinaryKolmogorovSmirnov(U) {
            comptime requireFloatLane(T, "weightedKolmogorovSmirnovScoreSliceAs");
            comptime requireFloatLane(U, "weightedKolmogorovSmirnovScoreSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);
            std.debug.assert(scratch_weights.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);
            for (weights[0..scores.len], scratch_weights[0..scores.len]) |weight, *dest| {
                dest.* = @floatCast(weight);
                if (dest.* < 0) return null;
            }

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                }
            }

            var positive_weight: U = 0;
            var negative_weight: U = 0;
            for (scratch_positive[0..scores.len], scratch_weights[0..scores.len]) |is_positive, weight| {
                if (is_positive) {
                    positive_weight += weight;
                } else {
                    negative_weight += weight;
                }
            }
            if (positive_weight == 0 or negative_weight == 0) return null;

            var true_positive_weight: U = 0;
            var false_positive_weight: U = 0;
            var best: ?BinaryKolmogorovSmirnov(U) = null;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var tied_positive_weight: U = 0;
                var tied_negative_weight: U = 0;
                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        tied_positive_weight += scratch_weights[j];
                    } else {
                        tied_negative_weight += scratch_weights[j];
                    }
                }
                if (tied_positive_weight == 0 and tied_negative_weight == 0) {
                    i = end;
                    continue;
                }

                true_positive_weight += tied_positive_weight;
                false_positive_weight += tied_negative_weight;
                const tpr = true_positive_weight / positive_weight;
                const fpr = false_positive_weight / negative_weight;
                const statistic = tpr - fpr;
                if (best == null or statistic > best.?.statistic) {
                    best = .{
                        .statistic = statistic,
                        .threshold = scratch_scores[i],
                        .true_positive_rate = tpr,
                        .false_positive_rate = fpr,
                    };
                }
                i = end;
            }
            return best;
        }

        /// Tie-aware ROC AUC for continuous scores and boolean ground-truth
        /// labels.
        ///
        /// Uses average ranks for tied scores. `scratch_scores` and
        /// `scratch_positive` must each have room for `scores.len` entries.
        pub inline fn rocAucScoreSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "rocAucScoreSliceAs");
            comptime requireFloatLane(U, "rocAucScoreSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] < scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                }
            }

            var positive_count: usize = 0;
            for (scratch_positive[0..scores.len]) |is_positive| {
                positive_count += @intFromBool(is_positive);
            }
            const negative_count = scores.len - positive_count;
            if (positive_count == 0 or negative_count == 0) return null;

            var positive_rank_sum: U = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var tied_positives: usize = 0;
                var j = i;
                while (j < end) : (j += 1) {
                    tied_positives += @intFromBool(scratch_positive[j]);
                }

                const average_rank = (@as(U, @floatFromInt(i + 1)) + @as(U, @floatFromInt(end))) / 2;
                positive_rank_sum += @as(U, @floatFromInt(tied_positives)) * average_rank;
                i = end;
            }

            const positives: U = @floatFromInt(positive_count);
            const negatives: U = @floatFromInt(negative_count);
            return (positive_rank_sum - positives * (positives + 1) / 2) / (positives * negatives);
        }

        /// Sample-weighted ROC AUC for continuous scores and boolean labels.
        ///
        /// Tied scores receive half credit. Negative weights are rejected; zero
        /// weights do not contribute.
        pub inline fn weightedRocAucScoreSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
        ) ?U {
            comptime requireFloatLane(T, "weightedRocAucScoreSliceAs");
            comptime requireFloatLane(U, "weightedRocAucScoreSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);
            std.debug.assert(scratch_weights.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);
            for (weights[0..scores.len], scratch_weights[0..scores.len]) |weight, *dest| {
                dest.* = @floatCast(weight);
                if (dest.* < 0) return null;
            }

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] < scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                }
            }

            var positive_weight: U = 0;
            var negative_weight: U = 0;
            for (scratch_positive[0..scores.len], scratch_weights[0..scores.len]) |is_positive, weight| {
                if (is_positive) {
                    positive_weight += weight;
                } else {
                    negative_weight += weight;
                }
            }
            if (positive_weight == 0 or negative_weight == 0) return null;

            var negative_weight_before: U = 0;
            var weighted_pair_sum: U = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var tied_positive_weight: U = 0;
                var tied_negative_weight: U = 0;
                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        tied_positive_weight += scratch_weights[j];
                    } else {
                        tied_negative_weight += scratch_weights[j];
                    }
                }
                weighted_pair_sum += tied_positive_weight * (negative_weight_before + tied_negative_weight / 2);
                negative_weight_before += tied_negative_weight;
                i = end;
            }
            return weighted_pair_sum / (positive_weight * negative_weight);
        }

        /// Average precision for continuous scores and boolean ground-truth
        /// labels.
        ///
        /// This is the step-wise area under the precision/recall curve:
        /// `sum((recall_n - recall_{n-1}) * precision_n)`, with tied scores
        /// processed as a group. Scratch buffers must each have room for
        /// `scores.len` entries.
        pub inline fn averagePrecisionScoreSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            scratch_scores: []T,
            scratch_positive: []bool,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "averagePrecisionScoreSliceAs");
            comptime requireFloatLane(U, "averagePrecisionScoreSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                }
            }

            var positive_count: usize = 0;
            for (scratch_positive[0..scores.len]) |is_positive| {
                positive_count += @intFromBool(is_positive);
            }
            if (positive_count == 0) return null;

            const positives: U = @floatFromInt(positive_count);
            var true_positive: usize = 0;
            var false_positive: usize = 0;
            var previous_recall: U = 0;
            var average_precision: U = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        true_positive += 1;
                    } else {
                        false_positive += 1;
                    }
                }

                const recall = @as(U, @floatFromInt(true_positive)) / positives;
                const precision = @as(U, @floatFromInt(true_positive)) / @as(U, @floatFromInt(true_positive + false_positive));
                average_precision += (recall - previous_recall) * precision;
                previous_recall = recall;
                i = end;
            }
            return average_precision;
        }

        /// Sample-weighted average precision for continuous scores and labels.
        ///
        /// Tied scores are processed as a group. Negative weights are rejected;
        /// zero weights do not contribute.
        pub inline fn weightedAveragePrecisionScoreSliceAs(
            scores: []const T,
            expected_positive: []const bool,
            weights: []const T,
            comptime U: type,
            scratch_scores: []T,
            scratch_positive: []bool,
            scratch_weights: []U,
        ) ?U {
            comptime requireFloatLane(T, "weightedAveragePrecisionScoreSliceAs");
            comptime requireFloatLane(U, "weightedAveragePrecisionScoreSliceAs");
            if (scores.len == 0 or expected_positive.len < scores.len or weights.len < scores.len) return null;
            std.debug.assert(scratch_scores.len >= scores.len);
            std.debug.assert(scratch_positive.len >= scores.len);
            std.debug.assert(scratch_weights.len >= scores.len);

            @memcpy(scratch_scores[0..scores.len], scores);
            @memcpy(scratch_positive[0..scores.len], expected_positive[0..scores.len]);
            for (weights[0..scores.len], scratch_weights[0..scores.len]) |weight, *dest| {
                dest.* = @floatCast(weight);
                if (dest.* < 0) return null;
            }

            var i: usize = 1;
            while (i < scores.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_scores[j] > scratch_scores[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_scores[j], &scratch_scores[j - 1]);
                    std.mem.swap(bool, &scratch_positive[j], &scratch_positive[j - 1]);
                    std.mem.swap(U, &scratch_weights[j], &scratch_weights[j - 1]);
                }
            }

            var positive_weight: U = 0;
            for (scratch_positive[0..scores.len], scratch_weights[0..scores.len]) |is_positive, weight| {
                if (is_positive) positive_weight += weight;
            }
            if (positive_weight == 0) return null;

            var true_positive_weight: U = 0;
            var false_positive_weight: U = 0;
            var previous_recall: U = 0;
            var average_precision: U = 0;
            i = 0;
            while (i < scores.len) {
                var end = i + 1;
                while (end < scores.len and scratch_scores[end] == scratch_scores[i]) : (end += 1) {}

                var j = i;
                while (j < end) : (j += 1) {
                    if (scratch_positive[j]) {
                        true_positive_weight += scratch_weights[j];
                    } else {
                        false_positive_weight += scratch_weights[j];
                    }
                }

                const predicted_weight = true_positive_weight + false_positive_weight;
                if (predicted_weight != 0) {
                    const recall = true_positive_weight / positive_weight;
                    const precision = true_positive_weight / predicted_weight;
                    average_precision += (recall - previous_recall) * precision;
                    previous_recall = recall;
                }
                i = end;
            }
            return average_precision;
        }

        /// Binary reliability/calibration curve for probabilistic scores.
        ///
        /// Probabilities represent confidence in the positive class and must be
        /// in `[0, 1]`. Equal-width bins over `[0, 1]` receive scratch sums and
        /// one point is emitted for each populated bin in ascending bin order.
        pub inline fn binaryReliabilityCurveSliceAs(
            probabilities: []const T,
            expected_positive: []const bool,
            bin_count: usize,
            comptime U: type,
            scratch_bin_confidence_sum: []U,
            scratch_bin_positive_count: []usize,
            scratch_bin_count: []usize,
            output: []BinaryReliabilityPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "binaryReliabilityCurveSliceAs");
            comptime requireFloatLane(U, "binaryReliabilityCurveSliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len or bin_count == 0) return null;
            if (scratch_bin_confidence_sum.len < bin_count or scratch_bin_positive_count.len < bin_count or scratch_bin_count.len < bin_count) return null;

            @memset(scratch_bin_confidence_sum[0..bin_count], 0);
            @memset(scratch_bin_positive_count[0..bin_count], 0);
            @memset(scratch_bin_count[0..bin_count], 0);

            for (probabilities, expected_positive[0..probabilities.len]) |probability, expected| {
                if (!(probability >= 0 and probability <= 1)) return null;
                const probability_wide: U = @floatCast(probability);
                var bin_index: usize = @intFromFloat(@floor(probability_wide * @as(U, @floatFromInt(bin_count))));
                if (bin_index >= bin_count) bin_index = bin_count - 1;
                scratch_bin_confidence_sum[bin_index] += probability_wide;
                scratch_bin_positive_count[bin_index] += @intFromBool(expected);
                scratch_bin_count[bin_index] += 1;
            }

            const bins: U = @floatFromInt(bin_count);
            var output_count: usize = 0;
            var bin_index: usize = 0;
            while (bin_index < bin_count) : (bin_index += 1) {
                const count = scratch_bin_count[bin_index];
                if (count == 0) continue;
                if (output_count >= output.len) return null;
                const count_float: U = @floatFromInt(count);
                const average_confidence = scratch_bin_confidence_sum[bin_index] / count_float;
                const observed_positive_rate = @as(U, @floatFromInt(scratch_bin_positive_count[bin_index])) / count_float;
                output[output_count] = .{
                    .bin_index = bin_index,
                    .lower_bound = @as(U, @floatFromInt(bin_index)) / bins,
                    .upper_bound = @as(U, @floatFromInt(bin_index + 1)) / bins,
                    .sample_count = count,
                    .average_confidence = average_confidence,
                    .observed_positive_rate = observed_positive_rate,
                    .calibration_error = @abs(average_confidence - observed_positive_rate),
                };
                output_count += 1;
            }
            return output_count;
        }

        /// Sample-weighted binary reliability/calibration curve.
        ///
        /// Negative weights are rejected; zero-weight samples do not populate
        /// bins. One point is emitted for each positive-weight populated bin.
        pub inline fn weightedBinaryReliabilityCurveSliceAs(
            probabilities: []const T,
            expected_positive: []const bool,
            weights: []const T,
            bin_count: usize,
            comptime U: type,
            scratch_bin_confidence_sum: []U,
            scratch_bin_positive_sum: []U,
            scratch_bin_weight_sum: []U,
            output: []WeightedBinaryReliabilityPoint(U),
        ) ?usize {
            comptime requireFloatLane(T, "weightedBinaryReliabilityCurveSliceAs");
            comptime requireFloatLane(U, "weightedBinaryReliabilityCurveSliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len or weights.len < probabilities.len or bin_count == 0) return null;
            if (scratch_bin_confidence_sum.len < bin_count or scratch_bin_positive_sum.len < bin_count or scratch_bin_weight_sum.len < bin_count) return null;

            @memset(scratch_bin_confidence_sum[0..bin_count], 0);
            @memset(scratch_bin_positive_sum[0..bin_count], 0);
            @memset(scratch_bin_weight_sum[0..bin_count], 0);

            var total_weight: U = 0;
            for (probabilities, expected_positive[0..probabilities.len], weights[0..probabilities.len]) |probability, expected, weight| {
                if (!(probability >= 0 and probability <= 1)) return null;
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const probability_wide: U = @floatCast(probability);
                const target: U = if (expected) 1 else 0;
                var bin_index: usize = @intFromFloat(@floor(probability_wide * @as(U, @floatFromInt(bin_count))));
                if (bin_index >= bin_count) bin_index = bin_count - 1;
                scratch_bin_confidence_sum[bin_index] += probability_wide * weight_wide;
                scratch_bin_positive_sum[bin_index] += target * weight_wide;
                scratch_bin_weight_sum[bin_index] += weight_wide;
                total_weight += weight_wide;
            }
            if (total_weight == 0) return null;

            const bins: U = @floatFromInt(bin_count);
            var output_count: usize = 0;
            var bin_index: usize = 0;
            while (bin_index < bin_count) : (bin_index += 1) {
                const bin_weight = scratch_bin_weight_sum[bin_index];
                if (bin_weight == 0) continue;
                if (output_count >= output.len) return null;
                const average_confidence = scratch_bin_confidence_sum[bin_index] / bin_weight;
                const observed_positive_rate = scratch_bin_positive_sum[bin_index] / bin_weight;
                output[output_count] = .{
                    .bin_index = bin_index,
                    .lower_bound = @as(U, @floatFromInt(bin_index)) / bins,
                    .upper_bound = @as(U, @floatFromInt(bin_index + 1)) / bins,
                    .weight_sum = bin_weight,
                    .average_confidence = average_confidence,
                    .observed_positive_rate = observed_positive_rate,
                    .calibration_error = @abs(average_confidence - observed_positive_rate),
                };
                output_count += 1;
            }
            return output_count;
        }

        /// Binary reliability/calibration summary for probabilistic scores.
        ///
        /// Probabilities represent confidence in the positive class and must be
        /// in `[0, 1]`. Equal-width bins over `[0, 1]` receive per-bin confidence
        /// sums, positive-label counts, and sample counts via the scratch slices.
        /// Returns ECE, MCE, Brier score, average confidence, and base positive
        /// rate in a single Zig-style helper.
        pub inline fn binaryCalibrationSummarySliceAs(
            probabilities: []const T,
            expected_positive: []const bool,
            bin_count: usize,
            comptime U: type,
            scratch_bin_confidence_sum: []U,
            scratch_bin_positive_count: []usize,
            scratch_bin_count: []usize,
        ) ?BinaryCalibrationSummary(U) {
            comptime requireFloatLane(T, "binaryCalibrationSummarySliceAs");
            comptime requireFloatLane(U, "binaryCalibrationSummarySliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len or bin_count == 0) return null;
            if (scratch_bin_confidence_sum.len < bin_count or scratch_bin_positive_count.len < bin_count or scratch_bin_count.len < bin_count) return null;

            @memset(scratch_bin_confidence_sum[0..bin_count], 0);
            @memset(scratch_bin_positive_count[0..bin_count], 0);
            @memset(scratch_bin_count[0..bin_count], 0);

            var confidence_sum: U = 0;
            var confidence_correction: U = 0;
            var brier_sum: U = 0;
            var brier_correction: U = 0;
            var positive_count: usize = 0;

            for (probabilities, expected_positive[0..probabilities.len]) |probability, expected| {
                if (!(probability >= 0 and probability <= 1)) return null;
                const probability_wide: U = @floatCast(probability);
                const target: U = if (expected) 1 else 0;
                const diff = probability_wide - target;
                const brier_value = diff * diff;

                const confidence_next = confidence_sum + probability_wide;
                if (@abs(confidence_sum) >= @abs(probability_wide)) {
                    confidence_correction += (confidence_sum - confidence_next) + probability_wide;
                } else {
                    confidence_correction += (probability_wide - confidence_next) + confidence_sum;
                }
                confidence_sum = confidence_next;

                const brier_next = brier_sum + brier_value;
                if (@abs(brier_sum) >= @abs(brier_value)) {
                    brier_correction += (brier_sum - brier_next) + brier_value;
                } else {
                    brier_correction += (brier_value - brier_next) + brier_sum;
                }
                brier_sum = brier_next;

                var bin_index: usize = @intFromFloat(@floor(probability_wide * @as(U, @floatFromInt(bin_count))));
                if (bin_index >= bin_count) bin_index = bin_count - 1;
                scratch_bin_confidence_sum[bin_index] += probability_wide;
                scratch_bin_positive_count[bin_index] += @intFromBool(expected);
                scratch_bin_count[bin_index] += 1;
                positive_count += @intFromBool(expected);
            }

            const n: U = @floatFromInt(probabilities.len);
            var expected_calibration_error: U = 0;
            var maximum_calibration_error: U = 0;
            var populated_bin_count: usize = 0;
            var bin_index: usize = 0;
            while (bin_index < bin_count) : (bin_index += 1) {
                const count = scratch_bin_count[bin_index];
                if (count == 0) continue;
                populated_bin_count += 1;
                const count_float: U = @floatFromInt(count);
                const average_confidence = scratch_bin_confidence_sum[bin_index] / count_float;
                const observed_positive_rate = @as(U, @floatFromInt(scratch_bin_positive_count[bin_index])) / count_float;
                const gap = @abs(average_confidence - observed_positive_rate);
                expected_calibration_error += (count_float / n) * gap;
                maximum_calibration_error = @max(maximum_calibration_error, gap);
            }

            return .{
                .expected_calibration_error = expected_calibration_error,
                .maximum_calibration_error = maximum_calibration_error,
                .brier_score = (brier_sum + brier_correction) / n,
                .average_confidence = (confidence_sum + confidence_correction) / n,
                .positive_rate = @as(U, @floatFromInt(positive_count)) / n,
                .row_count = probabilities.len,
                .populated_bin_count = populated_bin_count,
            };
        }

        /// Sample-weighted binary reliability/calibration summary.
        ///
        /// Negative weights are rejected; zero weights do not contribute to
        /// weighted metrics or populated bins.
        pub inline fn weightedBinaryCalibrationSummarySliceAs(
            probabilities: []const T,
            expected_positive: []const bool,
            weights: []const T,
            bin_count: usize,
            comptime U: type,
            scratch_bin_confidence_sum: []U,
            scratch_bin_positive_sum: []U,
            scratch_bin_weight_sum: []U,
        ) ?WeightedBinaryCalibrationSummary(U) {
            comptime requireFloatLane(T, "weightedBinaryCalibrationSummarySliceAs");
            comptime requireFloatLane(U, "weightedBinaryCalibrationSummarySliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len or weights.len < probabilities.len or bin_count == 0) return null;
            if (scratch_bin_confidence_sum.len < bin_count or scratch_bin_positive_sum.len < bin_count or scratch_bin_weight_sum.len < bin_count) return null;

            @memset(scratch_bin_confidence_sum[0..bin_count], 0);
            @memset(scratch_bin_positive_sum[0..bin_count], 0);
            @memset(scratch_bin_weight_sum[0..bin_count], 0);

            var confidence_sum: U = 0;
            var brier_sum: U = 0;
            var positive_sum: U = 0;
            var weight_sum: U = 0;

            for (probabilities, expected_positive[0..probabilities.len], weights[0..probabilities.len]) |probability, expected, weight| {
                if (!(probability >= 0 and probability <= 1)) return null;
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const probability_wide: U = @floatCast(probability);
                const target: U = if (expected) 1 else 0;
                const diff = probability_wide - target;
                const weighted_confidence = probability_wide * weight_wide;
                const weighted_positive = target * weight_wide;
                confidence_sum += weighted_confidence;
                brier_sum += diff * diff * weight_wide;
                positive_sum += weighted_positive;
                weight_sum += weight_wide;

                var bin_index: usize = @intFromFloat(@floor(probability_wide * @as(U, @floatFromInt(bin_count))));
                if (bin_index >= bin_count) bin_index = bin_count - 1;
                scratch_bin_confidence_sum[bin_index] += weighted_confidence;
                scratch_bin_positive_sum[bin_index] += weighted_positive;
                scratch_bin_weight_sum[bin_index] += weight_wide;
            }
            if (weight_sum == 0) return null;

            var expected_calibration_error: U = 0;
            var maximum_calibration_error: U = 0;
            var populated_bin_count: usize = 0;
            var bin_index: usize = 0;
            while (bin_index < bin_count) : (bin_index += 1) {
                const bin_weight = scratch_bin_weight_sum[bin_index];
                if (bin_weight == 0) continue;
                populated_bin_count += 1;
                const average_confidence = scratch_bin_confidence_sum[bin_index] / bin_weight;
                const observed_positive_rate = scratch_bin_positive_sum[bin_index] / bin_weight;
                const gap = @abs(average_confidence - observed_positive_rate);
                expected_calibration_error += (bin_weight / weight_sum) * gap;
                maximum_calibration_error = @max(maximum_calibration_error, gap);
            }

            return .{
                .expected_calibration_error = expected_calibration_error,
                .maximum_calibration_error = maximum_calibration_error,
                .brier_score = brier_sum / weight_sum,
                .average_confidence = confidence_sum / weight_sum,
                .positive_rate = positive_sum / weight_sum,
                .weight_sum = weight_sum,
                .row_count = probabilities.len,
                .populated_bin_count = populated_bin_count,
            };
        }

        /// Brier score for probabilistic binary predictions.
        ///
        /// Probabilities must be in `[0, 1]`. Returns null for empty input,
        /// insufficient labels, or out-of-range probabilities.
        pub inline fn brierScoreSliceAs(probabilities: []const T, expected_positive: []const bool, comptime U: type) ?U {
            comptime requireFloatLane(T, "brierScoreSliceAs");
            comptime requireFloatLane(U, "brierScoreSliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (probabilities, expected_positive[0..probabilities.len]) |probability, expected| {
                if (probability < 0 or probability > 1) return null;
                const target: U = if (expected) 1 else 0;
                const diff = @as(U, @floatCast(probability)) - target;
                const value = diff * diff;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(probabilities.len));
        }

        /// Sample-weighted Brier score for probabilistic binary predictions.
        ///
        /// Negative weights are rejected; zero weights do not contribute.
        pub inline fn weightedBrierScoreSliceAs(probabilities: []const T, expected_positive: []const bool, weights: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "weightedBrierScoreSliceAs");
            comptime requireFloatLane(U, "weightedBrierScoreSliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len or weights.len < probabilities.len) return null;
            var sum: U = 0;
            var weight_sum: U = 0;
            for (probabilities, expected_positive[0..probabilities.len], weights[0..probabilities.len]) |probability, expected, weight| {
                if (probability < 0 or probability > 1) return null;
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const target: U = if (expected) 1 else 0;
                const diff = @as(U, @floatCast(probability)) - target;
                sum += diff * diff * weight_wide;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return sum / weight_sum;
        }

        /// Binary log-loss for probabilistic binary predictions.
        ///
        /// Probabilities must be in `[0, 1]` and are clipped to
        /// `[epsilon, 1 - epsilon]` before taking logs.
        pub inline fn binaryLogLossSliceAs(probabilities: []const T, expected_positive: []const bool, comptime U: type, epsilon: U) ?U {
            comptime requireFloatLane(T, "binaryLogLossSliceAs");
            comptime requireFloatLane(U, "binaryLogLossSliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len) return null;
            if (epsilon < 0 or epsilon >= 0.5) return null;
            var sum: U = 0;
            var correction: U = 0;
            for (probabilities, expected_positive[0..probabilities.len]) |probability, expected| {
                if (probability < 0 or probability > 1) return null;
                const p = @min(@max(@as(U, @floatCast(probability)), epsilon), 1 - epsilon);
                const value = if (expected) -@log(p) else -@log(1 - p);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(probabilities.len));
        }

        /// Sample-weighted binary log-loss for probabilistic predictions.
        ///
        /// Probabilities are clipped to `[epsilon, 1 - epsilon]`; negative
        /// weights are rejected and zero weights do not contribute.
        pub inline fn weightedBinaryLogLossSliceAs(probabilities: []const T, expected_positive: []const bool, weights: []const T, comptime U: type, epsilon: U) ?U {
            comptime requireFloatLane(T, "weightedBinaryLogLossSliceAs");
            comptime requireFloatLane(U, "weightedBinaryLogLossSliceAs");
            if (probabilities.len == 0 or expected_positive.len < probabilities.len or weights.len < probabilities.len) return null;
            if (epsilon < 0 or epsilon >= 0.5) return null;
            var sum: U = 0;
            var weight_sum: U = 0;
            for (probabilities, expected_positive[0..probabilities.len], weights[0..probabilities.len]) |probability, expected, weight| {
                if (probability < 0 or probability > 1) return null;
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const p = @min(@max(@as(U, @floatCast(probability)), epsilon), 1 - epsilon);
                const value = if (expected) -@log(p) else -@log(1 - p);
                sum += value * weight_wide;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return sum / weight_sum;
        }

        /// Binary log-loss directly from logits.
        ///
        /// Uses the stable identity `max(x, 0) - y*x + log(1 + exp(-abs(x)))`
        /// and returns the mean loss. This avoids materializing sigmoid
        /// probabilities and remains stable for very large positive/negative
        /// logits.
        pub inline fn binaryLogLossWithLogitsSliceAs(logits: []const T, expected_positive: []const bool, comptime U: type) ?U {
            comptime requireFloatLane(T, "binaryLogLossWithLogitsSliceAs");
            comptime requireFloatLane(U, "binaryLogLossWithLogitsSliceAs");
            if (logits.len == 0 or expected_positive.len < logits.len) return null;

            var sum: U = 0;
            var correction: U = 0;
            for (logits, expected_positive[0..logits.len]) |logit, expected| {
                const x: U = @floatCast(logit);
                const target: U = if (expected) 1 else 0;
                const value = @max(x, 0) - target * x + @log(1 + @exp(-@abs(x)));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(logits.len));
        }

        /// Sample-weighted binary log-loss directly from logits.
        ///
        /// Uses the stable identity `max(x, 0) - y*x + log(1 + exp(-abs(x)))`.
        /// Negative weights are rejected, zero weights do not contribute, and
        /// the result is the weighted mean over nonzero weights.
        pub inline fn weightedBinaryLogLossWithLogitsSliceAs(logits: []const T, expected_positive: []const bool, weights: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "weightedBinaryLogLossWithLogitsSliceAs");
            comptime requireFloatLane(U, "weightedBinaryLogLossWithLogitsSliceAs");
            if (logits.len == 0 or expected_positive.len < logits.len or weights.len < logits.len) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            for (logits, expected_positive[0..logits.len], weights[0..logits.len]) |logit, expected, weight| {
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const x: U = @floatCast(logit);
                const target: U = if (expected) 1 else 0;
                const value = (@max(x, 0) - target * x + @log(1 + @exp(-@abs(x)))) * weight_wide;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / weight_sum;
        }

        /// Binary focal loss directly from logits.
        ///
        /// `alpha` weights positive examples, `1 - alpha` weights negatives,
        /// and `gamma` controls the focusing factor `(1 - p_t)^gamma`.
        /// Returns the mean focal loss without materializing a probability
        /// output slice.
        pub inline fn binaryFocalLossWithLogitsSliceAs(logits: []const T, expected_positive: []const bool, comptime U: type, alpha: U, gamma: U) ?U {
            comptime requireFloatLane(T, "binaryFocalLossWithLogitsSliceAs");
            comptime requireFloatLane(U, "binaryFocalLossWithLogitsSliceAs");
            if (logits.len == 0 or expected_positive.len < logits.len) return null;
            if (alpha < 0 or alpha > 1 or gamma < 0) return null;

            var sum: U = 0;
            var correction: U = 0;
            for (logits, expected_positive[0..logits.len]) |logit, expected| {
                const x: U = @floatCast(logit);
                const target: U = if (expected) 1 else 0;
                const ce = @max(x, 0) - target * x + @log(1 + @exp(-@abs(x)));
                const probability = if (x >= 0) blk: {
                    const z = @exp(-x);
                    break :blk 1 / (1 + z);
                } else blk: {
                    const z = @exp(x);
                    break :blk z / (1 + z);
                };
                const pt = if (expected) probability else 1 - probability;
                const alpha_t = if (expected) alpha else 1 - alpha;
                const focal = if (gamma == 0) @as(U, 1) else @exp(gamma * @log(@max(1 - pt, 0)));
                const value = alpha_t * focal * ce;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return (sum + correction) / @as(U, @floatFromInt(logits.len));
        }

        /// Sample-weighted binary focal loss directly from logits.
        ///
        /// `alpha` weights positive examples, `1 - alpha` weights negatives,
        /// `gamma` controls the focusing factor `(1 - p_t)^gamma`, and
        /// sample weights control the outer weighted mean. Negative weights are
        /// rejected and zero weights do not contribute.
        pub inline fn weightedBinaryFocalLossWithLogitsSliceAs(logits: []const T, expected_positive: []const bool, weights: []const T, comptime U: type, alpha: U, gamma: U) ?U {
            comptime requireFloatLane(T, "weightedBinaryFocalLossWithLogitsSliceAs");
            comptime requireFloatLane(U, "weightedBinaryFocalLossWithLogitsSliceAs");
            if (logits.len == 0 or expected_positive.len < logits.len or weights.len < logits.len) return null;
            if (alpha < 0 or alpha > 1 or gamma < 0) return null;

            var sum: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            for (logits, expected_positive[0..logits.len], weights[0..logits.len]) |logit, expected, weight| {
                const weight_wide: U = @floatCast(weight);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;
                const x: U = @floatCast(logit);
                const target: U = if (expected) 1 else 0;
                const ce = @max(x, 0) - target * x + @log(1 + @exp(-@abs(x)));
                const probability = if (x >= 0) blk: {
                    const z = @exp(-x);
                    break :blk 1 / (1 + z);
                } else blk: {
                    const z = @exp(x);
                    break :blk z / (1 + z);
                };
                const pt = if (expected) probability else 1 - probability;
                const alpha_t = if (expected) alpha else 1 - alpha;
                const focal = if (gamma == 0) @as(U, 1) else @exp(gamma * @log(@max(1 - pt, 0)));
                const value = alpha_t * focal * ce * weight_wide;
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return (sum + correction) / weight_sum;
        }

        /// Coefficient of determination (R²) for expected/actual values.
        ///
        /// Returns null for empty input, insufficient `actual` length, or zero
        /// variance in `expected`.
        pub inline fn r2ScoreSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "r2ScoreSliceAs");
            comptime requireFloatLane(U, "r2ScoreSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            const mean = meanSliceAs(expected, U).?;
            var sse: U = 0;
            var sst: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const e_wide: U = @floatCast(e);
                const residual = @as(U, @floatCast(a)) - e_wide;
                const centered = e_wide - mean;
                sse += residual * residual;
                sst += centered * centered;
            }
            if (sst == 0) return null;
            return 1 - sse / sst;
        }

        /// Explained variance score for expected/actual values.
        ///
        /// Computes `1 - Var(actual - expected) / Var(expected)`. Unlike R²,
        /// this ignores constant residual bias. Returns null for empty input,
        /// insufficient `actual` length, or zero variance in `expected`.
        pub inline fn explainedVarianceScoreSliceAs(expected: []const T, actual: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "explainedVarianceScoreSliceAs");
            comptime requireFloatLane(U, "explainedVarianceScoreSliceAs");
            if (expected.len == 0 or actual.len < expected.len) return null;
            const expected_mean = meanSliceAs(expected, U).?;
            var residual_mean: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                residual_mean += @as(U, @floatCast(a)) - @as(U, @floatCast(e));
            }
            residual_mean /= @as(U, @floatFromInt(expected.len));

            var residual_variance_sum: U = 0;
            var expected_variance_sum: U = 0;
            for (expected, actual[0..expected.len]) |e, a| {
                const e_wide: U = @floatCast(e);
                const residual_centered = (@as(U, @floatCast(a)) - e_wide) - residual_mean;
                const expected_centered = e_wide - expected_mean;
                residual_variance_sum += residual_centered * residual_centered;
                expected_variance_sum += expected_centered * expected_centered;
            }
            if (expected_variance_sum == 0) return null;
            return 1 - residual_variance_sum / expected_variance_sum;
        }

        /// Z-score standardizes a floating-point slice into `output`.
        ///
        /// Values are mapped to `(value - mean) / stddev`. Empty input writes
        /// nothing. Constant input writes `constant_fill` for each item.
        pub inline fn standardizeZScoreSliceAs(
            input: []const T,
            output: []T,
            comptime U: type,
            constant_fill: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeZScoreSliceAs");
            comptime requireFloatLane(U, "standardizeZScoreSliceAs");
            const mean = meanSliceAs(input, U) orelse return 0;
            std.debug.assert(output.len >= input.len);
            const stddev = stddevSliceAs(input, U).?;
            if (stddev == 0) {
                for (output[0..input.len]) |*dest| dest.* = constant_fill;
                return input.len;
            }

            const mean_v = splat(@as(T, @floatCast(mean)));
            const stddev_v = splat(@as(T, @floatCast(stddev)));
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).sub(mean_v).div(stddev_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = @as(T, @floatCast((@as(U, @floatCast(input[i])) - mean) / stddev));
            }
            return input.len;
        }

        pub inline fn standardizeZScoreSliceCheckedAs(
            input: []const T,
            output: []T,
            comptime U: type,
            constant_fill: T,
        ) ?usize {
            if (output.len < input.len) return null;
            return standardizeZScoreSliceAs(input, output, U, constant_fill);
        }

        /// Z-score standardizes every row in a flat row-major matrix.
        ///
        /// `input` contains `row_count * dimension` values and `output`
        /// receives the same number of standardized values. Empty input or
        /// invalid dimensions write nothing and return 0. Constant rows write
        /// `constant_fill` for each item in that row.
        pub inline fn standardizeZScoreRowsSliceAs(
            input: []const T,
            dimension: usize,
            output: []T,
            comptime U: type,
            constant_fill: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeZScoreRowsSliceAs");
            comptime requireFloatLane(U, "standardizeZScoreRowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            std.debug.assert(output.len >= input.len);
            const rows = input.len / dimension;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                _ = standardizeZScoreSliceAs(input[start..][0..dimension], output[start..][0..dimension], U, constant_fill);
            }
            return input.len;
        }

        pub inline fn standardizeZScoreRowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            output: []T,
            comptime U: type,
            constant_fill: T,
        ) ?usize {
            comptime requireFloatLane(T, "standardizeZScoreRowsSliceCheckedAs");
            comptime requireFloatLane(U, "standardizeZScoreRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (output.len < input.len) return null;
            return standardizeZScoreRowsSliceAs(input, dimension, output, U, constant_fill);
        }

        /// Z-score standardizes only lanes selected by `predicate`.
        ///
        /// Selected values are mapped to `(value - mean) / stddev`, where mean
        /// and stddev are computed over selected lanes only. Predicate-false
        /// lanes write `otherwise`. If no lane matches, nothing is written and
        /// 0 is returned. If selected lanes have zero variance, selected outputs
        /// receive `constant_fill`.
        pub inline fn standardizeZScoreSliceWhereAs(
            input: []const T,
            output: []T,
            comptime predicate: fn (T) bool,
            comptime U: type,
            constant_fill: T,
            otherwise: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeZScoreSliceWhereAs");
            comptime requireFloatLane(U, "standardizeZScoreSliceWhereAs");
            std.debug.assert(output.len >= input.len);

            const summary = summaryStatsSliceWhereAs(input, predicate, U) orelse return 0;
            if (summary.variance == 0) {
                var i: usize = 0;
                while (i + lanes <= input.len) : (i += lanes) {
                    const v = load(input[i..]);
                    blend(v.maskFrom(predicate), splat(constant_fill), splat(otherwise)).store(output[i..]);
                }
                while (i < input.len) : (i += 1) {
                    output[i] = if (predicate(input[i])) constant_fill else otherwise;
                }
                return summary.count;
            }

            const mean_v = splat(@as(T, @floatCast(summary.mean)));
            const stddev_v = splat(@as(T, @floatCast(summary.stddev)));
            const otherwise_v = splat(otherwise);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const standardized = v.sub(mean_v).div(stddev_v);
                blend(v.maskFrom(predicate), standardized, otherwise_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = if (predicate(input[i])) @as(T, @floatCast((@as(U, @floatCast(input[i])) - summary.mean) / summary.stddev)) else otherwise;
            }
            return summary.count;
        }

        pub inline fn standardizeZScoreSliceWhereCheckedAs(
            input: []const T,
            output: []T,
            comptime predicate: fn (T) bool,
            comptime U: type,
            constant_fill: T,
            otherwise: T,
        ) ?usize {
            if (output.len < input.len) return null;
            return standardizeZScoreSliceWhereAs(input, output, predicate, U, constant_fill, otherwise);
        }

        /// Robustly standardizes a floating-point slice into `output`.
        ///
        /// Values are mapped to `(value - median) / IQR`, where IQR is
        /// `Q3 - Q1` using interpolated quartiles. Empty input writes nothing.
        /// Constant or zero-IQR input writes `constant_fill` for every item.
        pub inline fn standardizeRobustIqrSliceAs(
            input: []const T,
            output: []T,
            scratch: []T,
            comptime U: type,
            constant_fill: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeRobustIqrSliceAs");
            comptime requireFloatLane(U, "standardizeRobustIqrSliceAs");
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= input.len);
            std.debug.assert(scratch.len >= input.len);

            const median = medianInterpolatedSliceAs(input, scratch, U).?;
            const iqr = interquartileRangeSliceAs(input, scratch, U).?;
            if (iqr == 0) {
                for (output[0..input.len]) |*dest| dest.* = constant_fill;
                return input.len;
            }

            const median_v = splat(@as(T, @floatCast(median)));
            const iqr_v = splat(@as(T, @floatCast(iqr)));
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).sub(median_v).div(iqr_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = @as(T, @floatCast((@as(U, @floatCast(input[i])) - median) / iqr));
            }
            return input.len;
        }

        pub inline fn standardizeRobustIqrSliceCheckedAs(
            input: []const T,
            output: []T,
            scratch: []T,
            comptime U: type,
            constant_fill: T,
        ) ?usize {
            if (output.len < input.len or scratch.len < input.len) return null;
            return standardizeRobustIqrSliceAs(input, output, scratch, U, constant_fill);
        }

        /// Robustly IQR-standardizes every row in a flat row-major matrix.
        ///
        /// `scratch` only needs room for one row (`dimension` values) and is
        /// reused for each row. Empty input or invalid dimensions write
        /// nothing and return 0. Constant or zero-IQR rows write
        /// `constant_fill` for each item in that row.
        pub inline fn standardizeRobustIqrRowsSliceAs(
            input: []const T,
            dimension: usize,
            output: []T,
            scratch: []T,
            comptime U: type,
            constant_fill: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeRobustIqrRowsSliceAs");
            comptime requireFloatLane(U, "standardizeRobustIqrRowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            std.debug.assert(output.len >= input.len);
            std.debug.assert(scratch.len >= dimension);

            const rows = input.len / dimension;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                _ = standardizeRobustIqrSliceAs(input[start..][0..dimension], output[start..][0..dimension], scratch[0..dimension], U, constant_fill);
            }
            return input.len;
        }

        pub inline fn standardizeRobustIqrRowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            output: []T,
            scratch: []T,
            comptime U: type,
            constant_fill: T,
        ) ?usize {
            comptime requireFloatLane(T, "standardizeRobustIqrRowsSliceCheckedAs");
            comptime requireFloatLane(U, "standardizeRobustIqrRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (output.len < input.len or scratch.len < dimension) return null;
            return standardizeRobustIqrRowsSliceAs(input, dimension, output, scratch, U, constant_fill);
        }

        /// Robustly standardizes only lanes selected by `predicate`.
        ///
        /// Selected values are mapped to `(value - median) / IQR`, where
        /// median and IQR are computed over selected lanes only. Predicate-false
        /// lanes write `otherwise`. If no lane matches, nothing is written and
        /// 0 is returned. If selected lanes have zero IQR, selected outputs
        /// receive `constant_fill`.
        pub inline fn standardizeRobustIqrSliceWhereAs(
            input: []const T,
            output: []T,
            scratch: []T,
            selected_scratch: []T,
            comptime predicate: fn (T) bool,
            comptime U: type,
            constant_fill: T,
            otherwise: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeRobustIqrSliceWhereAs");
            comptime requireFloatLane(U, "standardizeRobustIqrSliceWhereAs");
            std.debug.assert(output.len >= input.len);
            std.debug.assert(scratch.len >= input.len);
            std.debug.assert(selected_scratch.len >= input.len);

            var selected_count: usize = 0;
            for (input) |value| {
                if (predicate(value)) {
                    selected_scratch[selected_count] = value;
                    selected_count += 1;
                }
            }
            if (selected_count == 0) return 0;

            const selected = selected_scratch[0..selected_count];
            const median = medianInterpolatedSliceAs(selected, scratch, U).?;
            const iqr = interquartileRangeSliceAs(selected, scratch, U).?;

            if (iqr == 0) {
                var i: usize = 0;
                while (i + lanes <= input.len) : (i += lanes) {
                    const v = load(input[i..]);
                    blend(v.maskFrom(predicate), splat(constant_fill), splat(otherwise)).store(output[i..]);
                }
                while (i < input.len) : (i += 1) {
                    output[i] = if (predicate(input[i])) constant_fill else otherwise;
                }
                return selected_count;
            }

            const median_v = splat(@as(T, @floatCast(median)));
            const iqr_v = splat(@as(T, @floatCast(iqr)));
            const otherwise_v = splat(otherwise);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const standardized = v.sub(median_v).div(iqr_v);
                blend(v.maskFrom(predicate), standardized, otherwise_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = if (predicate(input[i])) @as(T, @floatCast((@as(U, @floatCast(input[i])) - median) / iqr)) else otherwise;
            }
            return selected_count;
        }

        pub inline fn standardizeRobustIqrSliceWhereCheckedAs(
            input: []const T,
            output: []T,
            scratch: []T,
            selected_scratch: []T,
            comptime predicate: fn (T) bool,
            comptime U: type,
            constant_fill: T,
            otherwise: T,
        ) ?usize {
            if (output.len < input.len or scratch.len < input.len or selected_scratch.len < input.len) return null;
            return standardizeRobustIqrSliceWhereAs(input, output, scratch, selected_scratch, predicate, U, constant_fill, otherwise);
        }

        /// Robustly standardizes using median absolute deviation.
        ///
        /// Values are mapped to `(value - median) / MAD`. Empty input writes
        /// nothing. Constant or zero-MAD input writes `constant_fill` for every
        /// item. `deviation_scratch` must have room for `input.len` values of
        /// `U`.
        pub inline fn standardizeRobustMadSliceAs(
            input: []const T,
            output: []T,
            scratch: []T,
            comptime U: type,
            deviation_scratch: []U,
            constant_fill: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeRobustMadSliceAs");
            comptime requireFloatLane(U, "standardizeRobustMadSliceAs");
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= input.len);
            std.debug.assert(scratch.len >= input.len);
            std.debug.assert(deviation_scratch.len >= input.len);

            const median = medianInterpolatedSliceAs(input, scratch, U).?;
            const mad = medianAbsoluteDeviationSliceAs(input, scratch, U, deviation_scratch).?;
            if (mad == 0) {
                for (output[0..input.len]) |*dest| dest.* = constant_fill;
                return input.len;
            }

            const median_v = splat(@as(T, @floatCast(median)));
            const mad_v = splat(@as(T, @floatCast(mad)));
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).sub(median_v).div(mad_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = @as(T, @floatCast((@as(U, @floatCast(input[i])) - median) / mad));
            }
            return input.len;
        }

        pub inline fn standardizeRobustMadSliceCheckedAs(
            input: []const T,
            output: []T,
            scratch: []T,
            comptime U: type,
            deviation_scratch: []U,
            constant_fill: T,
        ) ?usize {
            if (output.len < input.len or scratch.len < input.len or deviation_scratch.len < input.len) return null;
            return standardizeRobustMadSliceAs(input, output, scratch, U, deviation_scratch, constant_fill);
        }

        /// Robustly MAD-standardizes every row in a flat row-major matrix.
        ///
        /// `scratch` and `deviation_scratch` only need room for one row
        /// (`dimension` values) and are reused for each row. Empty input or
        /// invalid dimensions write nothing and return 0. Constant or zero-MAD
        /// rows write `constant_fill` for each item in that row.
        pub inline fn standardizeRobustMadRowsSliceAs(
            input: []const T,
            dimension: usize,
            output: []T,
            scratch: []T,
            comptime U: type,
            deviation_scratch: []U,
            constant_fill: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeRobustMadRowsSliceAs");
            comptime requireFloatLane(U, "standardizeRobustMadRowsSliceAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            std.debug.assert(output.len >= input.len);
            std.debug.assert(scratch.len >= dimension);
            std.debug.assert(deviation_scratch.len >= dimension);

            const rows = input.len / dimension;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                _ = standardizeRobustMadSliceAs(input[start..][0..dimension], output[start..][0..dimension], scratch[0..dimension], U, deviation_scratch[0..dimension], constant_fill);
            }
            return input.len;
        }

        pub inline fn standardizeRobustMadRowsSliceCheckedAs(
            input: []const T,
            dimension: usize,
            output: []T,
            scratch: []T,
            comptime U: type,
            deviation_scratch: []U,
            constant_fill: T,
        ) ?usize {
            comptime requireFloatLane(T, "standardizeRobustMadRowsSliceCheckedAs");
            comptime requireFloatLane(U, "standardizeRobustMadRowsSliceCheckedAs");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (output.len < input.len or scratch.len < dimension or deviation_scratch.len < dimension) return null;
            return standardizeRobustMadRowsSliceAs(input, dimension, output, scratch, U, deviation_scratch, constant_fill);
        }

        /// Robustly standardizes selected lanes using median absolute
        /// deviation.
        ///
        /// Predicate-false lanes write `otherwise`; no selected lanes returns
        /// 0. Zero-MAD selected lanes receive `constant_fill`.
        pub inline fn standardizeRobustMadSliceWhereAs(
            input: []const T,
            output: []T,
            scratch: []T,
            selected_scratch: []T,
            comptime predicate: fn (T) bool,
            comptime U: type,
            deviation_scratch: []U,
            constant_fill: T,
            otherwise: T,
        ) usize {
            comptime requireFloatLane(T, "standardizeRobustMadSliceWhereAs");
            comptime requireFloatLane(U, "standardizeRobustMadSliceWhereAs");
            std.debug.assert(output.len >= input.len);
            std.debug.assert(scratch.len >= input.len);
            std.debug.assert(selected_scratch.len >= input.len);
            std.debug.assert(deviation_scratch.len >= input.len);

            var selected_count: usize = 0;
            for (input) |value| {
                if (predicate(value)) {
                    selected_scratch[selected_count] = value;
                    selected_count += 1;
                }
            }
            if (selected_count == 0) return 0;

            const selected = selected_scratch[0..selected_count];
            const median = medianInterpolatedSliceAs(selected, scratch, U).?;
            const mad = medianAbsoluteDeviationSliceAs(selected, scratch, U, deviation_scratch).?;

            if (mad == 0) {
                var i: usize = 0;
                while (i + lanes <= input.len) : (i += lanes) {
                    const v = load(input[i..]);
                    blend(v.maskFrom(predicate), splat(constant_fill), splat(otherwise)).store(output[i..]);
                }
                while (i < input.len) : (i += 1) {
                    output[i] = if (predicate(input[i])) constant_fill else otherwise;
                }
                return selected_count;
            }

            const median_v = splat(@as(T, @floatCast(median)));
            const mad_v = splat(@as(T, @floatCast(mad)));
            const otherwise_v = splat(otherwise);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const standardized = v.sub(median_v).div(mad_v);
                blend(v.maskFrom(predicate), standardized, otherwise_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = if (predicate(input[i])) @as(T, @floatCast((@as(U, @floatCast(input[i])) - median) / mad)) else otherwise;
            }
            return selected_count;
        }

        pub inline fn standardizeRobustMadSliceWhereCheckedAs(
            input: []const T,
            output: []T,
            scratch: []T,
            selected_scratch: []T,
            comptime predicate: fn (T) bool,
            comptime U: type,
            deviation_scratch: []U,
            constant_fill: T,
            otherwise: T,
        ) ?usize {
            if (output.len < input.len or scratch.len < input.len or selected_scratch.len < input.len or deviation_scratch.len < input.len) return null;
            return standardizeRobustMadSliceWhereAs(input, output, scratch, selected_scratch, predicate, U, deviation_scratch, constant_fill, otherwise);
        }

        pub inline fn countSliceWhere(input: []const T, comptime predicate: fn (T) bool) usize {
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).countWhere(predicate);
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(predicate(input[i]));
            }
            return total;
        }

        pub inline fn countSliceEq(input: []const T, value: T) usize {
            if (comptime @typeInfo(T) == .int and @bitSizeOf(T) >= 32) {
                var total: usize = 0;
                var i: usize = 0;
                while (i + 32 <= input.len) : (i += 32) {
                    inline for (0..32) |offset| {
                        if (input[i + offset] == value) total += 1;
                    }
                }
                while (i < input.len) : (i += 1) {
                    if (input[i] == value) total += 1;
                }
                return total;
            }

            const value_v = splat(value);
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).eq(value_v).count();
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] == value);
            }
            return total;
        }

        pub inline fn countSliceNe(input: []const T, value: T) usize {
            if (comptime @typeInfo(T) == .int and @bitSizeOf(T) >= 32) {
                return input.len - countSliceEq(input, value);
            }

            const value_v = splat(value);
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).ne(value_v).count();
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] != value);
            }
            return total;
        }

        pub inline fn countSliceLt(input: []const T, value: T) usize {
            const value_v = splat(value);
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).lt(value_v).count();
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] < value);
            }
            return total;
        }

        pub inline fn countSliceLe(input: []const T, value: T) usize {
            const value_v = splat(value);
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).le(value_v).count();
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] <= value);
            }
            return total;
        }

        pub inline fn countSliceGt(input: []const T, value: T) usize {
            const value_v = splat(value);
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).gt(value_v).count();
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] > value);
            }
            return total;
        }

        pub inline fn countSliceGe(input: []const T, value: T) usize {
            const value_v = splat(value);
            var total: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                total += load(input[i..]).ge(value_v).count();
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] >= value);
            }
            return total;
        }

        /// Counts values in the half-open range `[lo, hi)`.
        pub inline fn countSliceInRange(input: []const T, lo: T, hi: T) usize {
            var total: usize = 0;
            var i: usize = 0;

            switch (@typeInfo(T)) {
                .int => {
                    if (hi <= lo) return 0;

                    const U = @Int(.unsigned, @bitSizeOf(T));
                    const UVec = Vec(U, lanes);
                    const offset_v = splat(@as(T, 0) -% lo);
                    const width_minus_one_v = UVec.splat(@as(U, @bitCast(hi)) -% @as(U, @bitCast(lo)) -% 1);
                    while (i + lanes <= input.len) : (i += lanes) {
                        total += load(input[i..]).addWrap(offset_v).bitCast(U).le(width_minus_one_v).count();
                    }
                },
                .float => {
                    const hi_v = splat(hi);
                    const lo_v = splat(lo);
                    while (i + lanes <= input.len) : (i += lanes) {
                        const v = load(input[i..]);
                        total += v.ge(lo_v).bitAnd(v.lt(hi_v)).count();
                    }
                },
                else => unreachable,
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] >= lo and input[i] < hi);
            }
            return total;
        }

        /// Counts values in the closed range `[lo, hi]`.
        pub inline fn countSliceInClosedRange(input: []const T, lo: T, hi: T) usize {
            var total: usize = 0;
            var i: usize = 0;

            switch (@typeInfo(T)) {
                .int => {
                    if (hi < lo) return 0;

                    const U = @Int(.unsigned, @bitSizeOf(T));
                    const UVec = Vec(U, lanes);
                    const offset_v = splat(@as(T, 0) -% lo);
                    const width_v = UVec.splat(@as(U, @bitCast(hi)) -% @as(U, @bitCast(lo)));
                    while (i + lanes <= input.len) : (i += lanes) {
                        total += load(input[i..]).addWrap(offset_v).bitCast(U).le(width_v).count();
                    }
                },
                .float => {
                    const lo_v = splat(lo);
                    const hi_v = splat(hi);
                    while (i + lanes <= input.len) : (i += lanes) {
                        const v = load(input[i..]);
                        total += v.ge(lo_v).bitAnd(v.le(hi_v)).count();
                    }
                },
                else => unreachable,
            }
            while (i < input.len) : (i += 1) {
                total += @intFromBool(input[i] >= lo and input[i] <= hi);
            }
            return total;
        }

        inline fn rangeMask(v: Self, lo: T, hi: T, comptime closed: bool) MaskType {
            return switch (@typeInfo(T)) {
                .int => blk: {
                    if (comptime closed) {
                        if (hi < lo) break :blk MaskType.allFalse();
                        const U = @Int(.unsigned, @bitSizeOf(T));
                        const UVec = Vec(U, lanes);
                        const offset_v = splat(@as(T, 0) -% lo);
                        const width_v = UVec.splat(@as(U, @bitCast(hi)) -% @as(U, @bitCast(lo)));
                        break :blk MaskType.init(v.addWrap(offset_v).bitCast(U).le(width_v).raw);
                    } else {
                        if (hi <= lo) break :blk MaskType.allFalse();
                        const U = @Int(.unsigned, @bitSizeOf(T));
                        const UVec = Vec(U, lanes);
                        const offset_v = splat(@as(T, 0) -% lo);
                        const width_minus_one_v = UVec.splat(@as(U, @bitCast(hi)) -% @as(U, @bitCast(lo)) -% 1);
                        break :blk MaskType.init(v.addWrap(offset_v).bitCast(U).le(width_minus_one_v).raw);
                    }
                },
                .float => blk: {
                    const lo_v = splat(lo);
                    const hi_v = splat(hi);
                    break :blk if (closed) v.ge(lo_v).bitAnd(v.le(hi_v)) else v.ge(lo_v).bitAnd(v.lt(hi_v));
                },
                else => unreachable,
            };
        }

        inline fn scalarInRange(value: T, lo: T, hi: T, comptime closed: bool) bool {
            return if (closed) value >= lo and value <= hi else value >= lo and value < hi;
        }

        pub inline fn anySliceInRange(input: []const T, lo: T, hi: T) bool {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (rangeMask(load(input[i..]), lo, hi, false).any()) return true;
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, false)) return true;
            }
            return false;
        }

        pub inline fn anySliceInClosedRange(input: []const T, lo: T, hi: T) bool {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (rangeMask(load(input[i..]), lo, hi, true).any()) return true;
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, true)) return true;
            }
            return false;
        }

        pub inline fn allSliceInRange(input: []const T, lo: T, hi: T) bool {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (!rangeMask(load(input[i..]), lo, hi, false).all()) return false;
            }
            while (i < input.len) : (i += 1) {
                if (!scalarInRange(input[i], lo, hi, false)) return false;
            }
            return true;
        }

        pub inline fn allSliceInClosedRange(input: []const T, lo: T, hi: T) bool {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (!rangeMask(load(input[i..]), lo, hi, true).all()) return false;
            }
            while (i < input.len) : (i += 1) {
                if (!scalarInRange(input[i], lo, hi, true)) return false;
            }
            return true;
        }

        pub inline fn anySliceWhere(input: []const T, comptime predicate: fn (T) bool) bool {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).anyWhere(predicate)) return true;
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) return true;
            }
            return false;
        }

        pub inline fn allSliceWhere(input: []const T, comptime predicate: fn (T) bool) bool {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (!load(input[i..]).allWhere(predicate)) return false;
            }
            while (i < input.len) : (i += 1) {
                if (!predicate(input[i])) return false;
            }
            return true;
        }

        inline fn anySliceCompare(input: []const T, value: T, comptime op: enum { eq, ne, lt, le, gt, ge }) bool {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = switch (op) {
                    .eq => v.eq(value_v),
                    .ne => v.ne(value_v),
                    .lt => v.lt(value_v),
                    .le => v.le(value_v),
                    .gt => v.gt(value_v),
                    .ge => v.ge(value_v),
                };
                if (mask.any()) return true;
            }
            while (i < input.len) : (i += 1) {
                const matched = switch (op) {
                    .eq => input[i] == value,
                    .ne => input[i] != value,
                    .lt => input[i] < value,
                    .le => input[i] <= value,
                    .gt => input[i] > value,
                    .ge => input[i] >= value,
                };
                if (matched) return true;
            }
            return false;
        }

        inline fn allSliceCompare(input: []const T, value: T, comptime op: enum { eq, ne, lt, le, gt, ge }) bool {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = switch (op) {
                    .eq => v.eq(value_v),
                    .ne => v.ne(value_v),
                    .lt => v.lt(value_v),
                    .le => v.le(value_v),
                    .gt => v.gt(value_v),
                    .ge => v.ge(value_v),
                };
                if (!mask.all()) return false;
            }
            while (i < input.len) : (i += 1) {
                const matched = switch (op) {
                    .eq => input[i] == value,
                    .ne => input[i] != value,
                    .lt => input[i] < value,
                    .le => input[i] <= value,
                    .gt => input[i] > value,
                    .ge => input[i] >= value,
                };
                if (!matched) return false;
            }
            return true;
        }

        pub inline fn anySliceEq(input: []const T, value: T) bool {
            return anySliceCompare(input, value, .eq);
        }

        pub inline fn anySliceNe(input: []const T, value: T) bool {
            return anySliceCompare(input, value, .ne);
        }

        pub inline fn anySliceLt(input: []const T, value: T) bool {
            return anySliceCompare(input, value, .lt);
        }

        pub inline fn anySliceLe(input: []const T, value: T) bool {
            return anySliceCompare(input, value, .le);
        }

        pub inline fn anySliceGt(input: []const T, value: T) bool {
            return anySliceCompare(input, value, .gt);
        }

        pub inline fn anySliceGe(input: []const T, value: T) bool {
            return anySliceCompare(input, value, .ge);
        }

        pub inline fn allSliceEq(input: []const T, value: T) bool {
            return allSliceCompare(input, value, .eq);
        }

        pub inline fn allSliceNe(input: []const T, value: T) bool {
            return allSliceCompare(input, value, .ne);
        }

        pub inline fn allSliceLt(input: []const T, value: T) bool {
            return allSliceCompare(input, value, .lt);
        }

        pub inline fn allSliceLe(input: []const T, value: T) bool {
            return allSliceCompare(input, value, .le);
        }

        pub inline fn allSliceGt(input: []const T, value: T) bool {
            return allSliceCompare(input, value, .gt);
        }

        pub inline fn allSliceGe(input: []const T, value: T) bool {
            return allSliceCompare(input, value, .ge);
        }

        pub inline fn firstSliceIndexWhere(input: []const T, comptime predicate: fn (T) bool) ?usize {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const mask = load(input[i..]).maskFrom(predicate);
                if (mask.firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexEq(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).eq(value_v).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] == value) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexNe(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).ne(value_v).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] != value) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexLt(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).lt(value_v).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] < value) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexLe(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).le(value_v).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] <= value) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexGt(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).gt(value_v).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] > value) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexGe(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (load(input[i..]).ge(value_v).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] >= value) return i;
            }
            return null;
        }

        inline fn firstSliceIndexRange(input: []const T, lo: T, hi: T, comptime closed: bool) ?usize {
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                if (rangeMask(load(input[i..]), lo, hi, closed).firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) return i;
            }
            return null;
        }

        pub inline fn firstSliceIndexInRange(input: []const T, lo: T, hi: T) ?usize {
            return firstSliceIndexRange(input, lo, hi, false);
        }

        pub inline fn firstSliceIndexInClosedRange(input: []const T, lo: T, hi: T) ?usize {
            return firstSliceIndexRange(input, lo, hi, true);
        }

        pub inline fn lastSliceIndexWhere(input: []const T, comptime predicate: fn (T) bool) ?usize {
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                const mask = load(input[i..]).maskFrom(predicate);
                if (mask.lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (predicate(input[i])) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexEq(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (load(input[i..]).eq(value_v).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (input[i] == value) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexNe(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (load(input[i..]).ne(value_v).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (input[i] != value) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexLt(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (load(input[i..]).lt(value_v).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (input[i] < value) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexLe(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (load(input[i..]).le(value_v).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (input[i] <= value) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexGt(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (load(input[i..]).gt(value_v).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (input[i] > value) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexGe(input: []const T, value: T) ?usize {
            const value_v = splat(value);
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (load(input[i..]).ge(value_v).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (input[i] >= value) return i;
            }
            return null;
        }

        inline fn lastSliceIndexRange(input: []const T, lo: T, hi: T, comptime closed: bool) ?usize {
            var i = input.len;
            while (i >= lanes) {
                i -= lanes;
                if (rangeMask(load(input[i..]), lo, hi, closed).lastTrue()) |lane_index| return i + lane_index;
            }
            while (i > 0) {
                i -= 1;
                if (scalarInRange(input[i], lo, hi, closed)) return i;
            }
            return null;
        }

        pub inline fn lastSliceIndexInRange(input: []const T, lo: T, hi: T) ?usize {
            return lastSliceIndexRange(input, lo, hi, false);
        }

        pub inline fn lastSliceIndexInClosedRange(input: []const T, lo: T, hi: T) ?usize {
            return lastSliceIndexRange(input, lo, hi, true);
        }

        inline fn appendMaskIndexes(output: []usize, written: *usize, base_index: usize, mask: MaskType) void {
            const indexes = mask.toIndexes();
            std.debug.assert(output.len >= written.* + indexes.count);
            var j: usize = 0;
            while (j < indexes.count) : (j += 1) {
                output[written.* + j] = base_index + indexes.indexes[j];
            }
            written.* += indexes.count;
        }

        pub inline fn findSliceIndexesWhere(input: []const T, output: []usize, comptime predicate: fn (T) bool) usize {
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).maskFrom(predicate));
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesWhereChecked(input: []const T, output: []usize, comptime predicate: fn (T) bool) ?usize {
            const needed = countSliceWhere(input, predicate);
            if (output.len < needed) return null;
            return findSliceIndexesWhere(input, output, predicate);
        }

        pub inline fn findSliceIndexesEq(input: []const T, output: []usize, value: T) usize {
            const value_v = splat(value);
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).eq(value_v));
            }
            while (i < input.len) : (i += 1) {
                if (input[i] == value) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesEqChecked(input: []const T, output: []usize, value: T) ?usize {
            const needed = countSliceEq(input, value);
            if (output.len < needed) return null;
            return findSliceIndexesEq(input, output, value);
        }

        pub inline fn findSliceIndexesNe(input: []const T, output: []usize, value: T) usize {
            const value_v = splat(value);
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).ne(value_v));
            }
            while (i < input.len) : (i += 1) {
                if (input[i] != value) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesNeChecked(input: []const T, output: []usize, value: T) ?usize {
            const needed = countSliceNe(input, value);
            if (output.len < needed) return null;
            return findSliceIndexesNe(input, output, value);
        }

        pub inline fn findSliceIndexesLt(input: []const T, output: []usize, value: T) usize {
            const value_v = splat(value);
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).lt(value_v));
            }
            while (i < input.len) : (i += 1) {
                if (input[i] < value) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesLtChecked(input: []const T, output: []usize, value: T) ?usize {
            const needed = countSliceLt(input, value);
            if (output.len < needed) return null;
            return findSliceIndexesLt(input, output, value);
        }

        pub inline fn findSliceIndexesLe(input: []const T, output: []usize, value: T) usize {
            const value_v = splat(value);
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).le(value_v));
            }
            while (i < input.len) : (i += 1) {
                if (input[i] <= value) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesLeChecked(input: []const T, output: []usize, value: T) ?usize {
            const needed = countSliceLe(input, value);
            if (output.len < needed) return null;
            return findSliceIndexesLe(input, output, value);
        }

        pub inline fn findSliceIndexesGt(input: []const T, output: []usize, value: T) usize {
            const value_v = splat(value);
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).gt(value_v));
            }
            while (i < input.len) : (i += 1) {
                if (input[i] > value) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesGtChecked(input: []const T, output: []usize, value: T) ?usize {
            const needed = countSliceGt(input, value);
            if (output.len < needed) return null;
            return findSliceIndexesGt(input, output, value);
        }

        pub inline fn findSliceIndexesGe(input: []const T, output: []usize, value: T) usize {
            const value_v = splat(value);
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, load(input[i..]).ge(value_v));
            }
            while (i < input.len) : (i += 1) {
                if (input[i] >= value) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn findSliceIndexesGeChecked(input: []const T, output: []usize, value: T) ?usize {
            const needed = countSliceGe(input, value);
            if (output.len < needed) return null;
            return findSliceIndexesGe(input, output, value);
        }

        inline fn findSliceIndexesRange(input: []const T, output: []usize, lo: T, hi: T, comptime closed: bool) usize {
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                appendMaskIndexes(output, &written, i, rangeMask(load(input[i..]), lo, hi, closed));
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) {
                    std.debug.assert(written < output.len);
                    output[written] = i;
                    written += 1;
                }
            }
            return written;
        }

        inline fn findSliceIndexesRangeChecked(input: []const T, output: []usize, lo: T, hi: T, comptime closed: bool) ?usize {
            const needed = if (closed) countSliceInClosedRange(input, lo, hi) else countSliceInRange(input, lo, hi);
            if (output.len < needed) return null;
            return findSliceIndexesRange(input, output, lo, hi, closed);
        }

        pub inline fn findSliceIndexesInRange(input: []const T, output: []usize, lo: T, hi: T) usize {
            return findSliceIndexesRange(input, output, lo, hi, false);
        }

        pub inline fn findSliceIndexesInRangeChecked(input: []const T, output: []usize, lo: T, hi: T) ?usize {
            return findSliceIndexesRangeChecked(input, output, lo, hi, false);
        }

        pub inline fn findSliceIndexesInClosedRange(input: []const T, output: []usize, lo: T, hi: T) usize {
            return findSliceIndexesRange(input, output, lo, hi, true);
        }

        pub inline fn findSliceIndexesInClosedRangeChecked(input: []const T, output: []usize, lo: T, hi: T) ?usize {
            return findSliceIndexesRangeChecked(input, output, lo, hi, true);
        }

        pub inline fn minSliceIndex(input: []const T) ?usize {
            if (input.len == 0) return null;
            var best = input[0];
            var best_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const chunk_min = v.reduceMin();
                if (chunk_min < best) {
                    best = chunk_min;
                    best_index = i + v.eq(splat(chunk_min)).firstTrue().?;
                }
            }
            while (i < input.len) : (i += 1) {
                if (input[i] < best) {
                    best = input[i];
                    best_index = i;
                }
            }
            return best_index;
        }

        pub inline fn maxSliceIndex(input: []const T) ?usize {
            if (input.len == 0) return null;
            var best = input[0];
            var best_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const chunk_max = v.reduceMax();
                if (chunk_max > best) {
                    best = chunk_max;
                    best_index = i + v.eq(splat(chunk_max)).firstTrue().?;
                }
            }
            while (i < input.len) : (i += 1) {
                if (input[i] > best) {
                    best = input[i];
                    best_index = i;
                }
            }
            return best_index;
        }

        pub const MinMaxIndexes = struct {
            min_index: usize,
            max_index: usize,
        };

        pub const Extrema = struct {
            min_value: T,
            min_index: usize,
            max_value: T,
            max_index: usize,
        };

        /// Returns min/max values and their earliest indexes in a single slice
        /// pass.
        ///
        /// This is the Zig-style fused form for callers that otherwise need
        /// `minSliceIndex`, `maxSliceIndex`, and the values at those indexes.
        /// Ties keep the earliest index.
        pub inline fn extremaSlice(input: []const T) ?Extrema {
            if (input.len == 0) return null;
            var min_value = input[0];
            var max_value = input[0];
            var min_index: usize = 0;
            var max_index: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const chunk_min = v.reduceMin();
                if (chunk_min < min_value) {
                    min_value = chunk_min;
                    min_index = i + v.eq(splat(chunk_min)).firstTrue().?;
                }
                const chunk_max = v.reduceMax();
                if (chunk_max > max_value) {
                    max_value = chunk_max;
                    max_index = i + v.eq(splat(chunk_max)).firstTrue().?;
                }
            }
            while (i < input.len) : (i += 1) {
                if (input[i] < min_value) {
                    min_value = input[i];
                    min_index = i;
                }
                if (input[i] > max_value) {
                    max_value = input[i];
                    max_index = i;
                }
            }
            return .{
                .min_value = min_value,
                .min_index = min_index,
                .max_value = max_value,
                .max_index = max_index,
            };
        }

        /// Returns both min and max indexes in a single slice pass.
        ///
        /// Ties keep the earliest index, matching `minSliceIndex` and
        /// `maxSliceIndex`.
        pub inline fn minMaxSliceIndexes(input: []const T) ?MinMaxIndexes {
            const extrema = extremaSlice(input) orelse return null;
            return .{ .min_index = extrema.min_index, .max_index = extrema.max_index };
        }

        /// Min-max normalizes a floating-point slice into `output`.
        ///
        /// Values are mapped to `(value - min) / (max - min)`. Empty input
        /// writes nothing. Constant input writes `constant_fill` for each item.
        pub inline fn normalizeMinMaxSlice(input: []const T, output: []T, constant_fill: T) usize {
            comptime requireFloatLane(T, "normalizeMinMaxSlice");
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= input.len);

            var min_value = input[0];
            var max_value = input[0];
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                min_value = @min(min_value, v.reduceMin());
                max_value = @max(max_value, v.reduceMax());
            }
            while (i < input.len) : (i += 1) {
                min_value = @min(min_value, input[i]);
                max_value = @max(max_value, input[i]);
            }

            if (min_value == max_value) {
                for (output[0..input.len]) |*dest| dest.* = constant_fill;
                return input.len;
            }

            const min_v = splat(min_value);
            const scale_v = splat(max_value - min_value);
            i = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).sub(min_v).div(scale_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = (input[i] - min_value) / (max_value - min_value);
            }
            return input.len;
        }

        pub inline fn normalizeMinMaxSliceChecked(input: []const T, output: []T, constant_fill: T) ?usize {
            comptime requireFloatLane(T, "normalizeMinMaxSliceChecked");
            if (output.len < input.len) return null;
            return normalizeMinMaxSlice(input, output, constant_fill);
        }

        /// Min-max normalizes every row in a flat row-major matrix.
        ///
        /// `input` contains `row_count * dimension` values and `output`
        /// receives the same number of normalized values. Empty input or
        /// invalid dimensions write nothing and return 0. Constant rows write
        /// `constant_fill` for each item in that row.
        pub inline fn normalizeMinMaxRowsSlice(input: []const T, dimension: usize, output: []T, constant_fill: T) usize {
            comptime requireFloatLane(T, "normalizeMinMaxRowsSlice");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            std.debug.assert(output.len >= input.len);
            const rows = input.len / dimension;
            var row: usize = 0;
            while (row < rows) : (row += 1) {
                const start = row * dimension;
                _ = normalizeMinMaxSlice(input[start..][0..dimension], output[start..][0..dimension], constant_fill);
            }
            return input.len;
        }

        pub inline fn normalizeMinMaxRowsSliceChecked(input: []const T, dimension: usize, output: []T, constant_fill: T) ?usize {
            comptime requireFloatLane(T, "normalizeMinMaxRowsSliceChecked");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (output.len < input.len) return null;
            return normalizeMinMaxRowsSlice(input, dimension, output, constant_fill);
        }

        /// Min-max normalizes only lanes selected by `predicate`.
        ///
        /// Selected values are mapped to `(value - min) / (max - min)`, where
        /// min/max are computed over selected lanes only. Predicate-false lanes
        /// write `otherwise`. If no lane matches, nothing is written and 0 is
        /// returned. If selected lanes are constant, selected outputs receive
        /// `constant_fill`.
        pub inline fn normalizeMinMaxSliceWhere(
            input: []const T,
            output: []T,
            comptime predicate: fn (T) bool,
            constant_fill: T,
            otherwise: T,
        ) usize {
            comptime requireFloatLane(T, "normalizeMinMaxSliceWhere");
            std.debug.assert(output.len >= input.len);

            const extrema = summaryStatsSliceWhereAs(input, predicate, T) orelse return 0;
            const selected_count = extrema.count;
            const min_value = extrema.min;
            const max_value = extrema.max;

            if (min_value == max_value) {
                var i: usize = 0;
                while (i + lanes <= input.len) : (i += lanes) {
                    const v = load(input[i..]);
                    blend(v.maskFrom(predicate), splat(constant_fill), splat(otherwise)).store(output[i..]);
                }
                while (i < input.len) : (i += 1) {
                    output[i] = if (predicate(input[i])) constant_fill else otherwise;
                }
                return selected_count;
            }

            const min_v = splat(min_value);
            const scale_v = splat(max_value - min_value);
            const otherwise_v = splat(otherwise);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const normalized = v.sub(min_v).div(scale_v);
                blend(v.maskFrom(predicate), normalized, otherwise_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = if (predicate(input[i])) (input[i] - min_value) / (max_value - min_value) else otherwise;
            }
            return selected_count;
        }

        pub inline fn normalizeMinMaxSliceWhereChecked(
            input: []const T,
            output: []T,
            comptime predicate: fn (T) bool,
            constant_fill: T,
            otherwise: T,
        ) ?usize {
            comptime requireFloatLane(T, "normalizeMinMaxSliceWhereChecked");
            if (output.len < input.len) return null;
            return normalizeMinMaxSliceWhere(input, output, predicate, constant_fill, otherwise);
        }

        /// Stable softmax over a floating-point slice.
        ///
        /// Computes `exp(x - max(x)) / sum(exp(x - max(x)))` into `output` and
        /// returns the number of probabilities written.
        pub inline fn softmaxSlice(input: []const T, output: []T) usize {
            comptime requireFloatLane(T, "softmaxSlice");
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= input.len);

            var max_value = input[0];
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                max_value = @max(max_value, load(input[i..]).reduceMax());
            }
            while (i < input.len) : (i += 1) {
                max_value = @max(max_value, input[i]);
            }

            const max_v = splat(max_value);
            var sum: T = 0;
            i = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const values = load(input[i..]).sub(max_v).exp();
                values.store(output[i..]);
                sum += values.reduceAdd();
            }
            while (i < input.len) : (i += 1) {
                const value = @exp(input[i] - max_value);
                output[i] = value;
                sum += value;
            }

            const sum_v = splat(sum);
            i = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(output[i..]).div(sum_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] /= sum;
            }
            return input.len;
        }

        pub inline fn softmaxSliceChecked(input: []const T, output: []T) ?usize {
            comptime requireFloatLane(T, "softmaxSliceChecked");
            if (output.len < input.len) return null;
            return softmaxSlice(input, output);
        }

        /// Stable log-softmax over a floating-point slice.
        ///
        /// Computes `x - max(x) - log(sum(exp(x - max(x))))` into `output` and
        /// returns the number of log probabilities written.
        pub inline fn logSoftmaxSlice(input: []const T, output: []T) usize {
            comptime requireFloatLane(T, "logSoftmaxSlice");
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= input.len);

            var max_value = input[0];
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                max_value = @max(max_value, load(input[i..]).reduceMax());
            }
            while (i < input.len) : (i += 1) {
                max_value = @max(max_value, input[i]);
            }

            const max_v = splat(max_value);
            var sum: T = 0;
            i = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                sum += load(input[i..]).sub(max_v).exp().reduceAdd();
            }
            while (i < input.len) : (i += 1) {
                sum += @exp(input[i] - max_value);
            }

            const log_sum = @log(sum);
            const log_sum_v = splat(log_sum);
            i = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                load(input[i..]).sub(max_v).sub(log_sum_v).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                output[i] = input[i] - max_value - log_sum;
            }
            return input.len;
        }

        pub inline fn logSoftmaxSliceChecked(input: []const T, output: []T) ?usize {
            comptime requireFloatLane(T, "logSoftmaxSliceChecked");
            if (output.len < input.len) return null;
            return logSoftmaxSlice(input, output);
        }

        /// Stable row-wise softmax over row-major logits.
        ///
        /// `logits` contains `row_count * class_count` values and `output`
        /// receives the same number of probabilities. Returns null for invalid
        /// dimensions or insufficient output space.
        pub inline fn softmaxRowsSlice(logits: []const T, class_count: usize, output: []T) ?usize {
            comptime requireFloatLane(T, "softmaxRowsSlice");
            if (class_count == 0 or logits.len == 0 or logits.len % class_count != 0) return null;
            if (output.len < logits.len) return null;
            const row_count = logits.len / class_count;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const offset = row * class_count;
                _ = softmaxSlice(logits[offset..][0..class_count], output[offset..][0..class_count]);
            }
            return logits.len;
        }

        /// Stable row-wise log-softmax over row-major logits.
        ///
        /// `logits` contains `row_count * class_count` values and `output`
        /// receives the same number of log-probabilities. Returns null for
        /// invalid dimensions or insufficient output space.
        pub inline fn logSoftmaxRowsSlice(logits: []const T, class_count: usize, output: []T) ?usize {
            comptime requireFloatLane(T, "logSoftmaxRowsSlice");
            if (class_count == 0 or logits.len == 0 or logits.len % class_count != 0) return null;
            if (output.len < logits.len) return null;
            const row_count = logits.len / class_count;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const offset = row * class_count;
                _ = logSoftmaxSlice(logits[offset..][0..class_count], output[offset..][0..class_count]);
            }
            return logits.len;
        }

        /// Cross entropy between target probabilities and predicted
        /// probabilities: `-sum(target * log(predicted))`.
        ///
        /// Returns null for empty input, insufficient `predicted` length, or
        /// non-positive predicted probabilities.
        pub inline fn crossEntropySliceAs(target: []const T, predicted: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "crossEntropySliceAs");
            comptime requireFloatLane(U, "crossEntropySliceAs");
            if (target.len == 0 or predicted.len < target.len) return null;

            var sum: U = 0;
            var correction: U = 0;
            for (target, predicted[0..target.len]) |t, p| {
                if (p <= 0) return null;
                const value = -@as(U, @floatCast(t)) * @log(@as(U, @floatCast(p)));
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        /// Cross entropy between target probabilities and logits.
        ///
        /// Computes `-sum(target * log_softmax(logits))` via log-sum-exp
        /// without materializing softmax probabilities.
        pub inline fn softmaxCrossEntropyWithLogitsSliceAs(target: []const T, logits: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "softmaxCrossEntropyWithLogitsSliceAs");
            comptime requireFloatLane(U, "softmaxCrossEntropyWithLogitsSliceAs");
            if (target.len == 0 or logits.len < target.len) return null;

            var max_value: U = @floatCast(logits[0]);
            for (logits[0..target.len]) |logit| {
                max_value = @max(max_value, @as(U, @floatCast(logit)));
            }

            var exp_sum: U = 0;
            for (logits[0..target.len]) |logit| {
                exp_sum += @exp(@as(U, @floatCast(logit)) - max_value);
            }
            const log_sum_exp = max_value + @log(exp_sum);

            var sum: U = 0;
            var correction: U = 0;
            for (target, logits[0..target.len]) |target_value, logit| {
                if (target_value < 0) return null;
                const value = -@as(U, @floatCast(target_value)) * (@as(U, @floatCast(logit)) - log_sum_exp);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        /// Mean sparse softmax cross entropy from row-major logits and labels.
        ///
        /// `logits` contains `row_count * class_count` scores, one row per
        /// example. `expected_labels[row]` must be in `0..class_count`. The
        /// computation uses a stable log-sum-exp pass and never materializes
        /// probabilities, making it a Zig-style ML pipeline helper rather than
        /// a sequence of primitive vector operations.
        pub inline fn sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(
            logits: []const T,
            expected_labels: []const usize,
            class_count: usize,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs");
            comptime requireFloatLane(U, "sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs");
            if (class_count == 0 or logits.len == 0 or logits.len % class_count != 0) return null;
            const row_count = logits.len / class_count;
            if (expected_labels.len < row_count) return null;

            var total_loss: U = 0;
            var correction: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;

                const row_logits = logits[row * class_count ..][0..class_count];
                var max_value: U = @floatCast(row_logits[0]);
                var i: usize = 0;
                while (i + lanes <= class_count) : (i += lanes) {
                    max_value = @max(max_value, load(row_logits[i..]).cast(U).reduceMax());
                }
                while (i < class_count) : (i += 1) {
                    max_value = @max(max_value, @as(U, @floatCast(row_logits[i])));
                }

                var exp_sum: U = 0;
                i = 0;
                while (i + lanes <= class_count) : (i += lanes) {
                    exp_sum += load(row_logits[i..]).cast(U).sub(Vec(U, lanes).splat(max_value)).exp().reduceAdd();
                }
                while (i < class_count) : (i += 1) {
                    exp_sum += @exp(@as(U, @floatCast(row_logits[i])) - max_value);
                }

                const log_sum_exp = max_value + @log(exp_sum);
                const loss = log_sum_exp - @as(U, @floatCast(row_logits[expected_label]));
                const next = total_loss + loss;
                if (@abs(total_loss) >= @abs(loss)) {
                    correction += (total_loss - next) + loss;
                } else {
                    correction += (loss - next) + total_loss;
                }
                total_loss = next;
            }

            return (total_loss + correction) / @as(U, @floatFromInt(row_count));
        }

        /// Sample-weighted sparse softmax cross entropy from row-major logits and labels.
        ///
        /// This is the weighted counterpart to
        /// `sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs`. Negative weights
        /// are rejected and zero-weight rows do not contribute.
        pub inline fn weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(
            logits: []const T,
            expected_labels: []const usize,
            row_weights: []const T,
            class_count: usize,
            comptime U: type,
        ) ?U {
            comptime requireFloatLane(T, "weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs");
            comptime requireFloatLane(U, "weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs");
            if (class_count == 0 or logits.len == 0 or logits.len % class_count != 0) return null;
            const row_count = logits.len / class_count;
            if (expected_labels.len < row_count or row_weights.len < row_count) return null;

            var total_loss: U = 0;
            var correction: U = 0;
            var weight_sum: U = 0;
            var row: usize = 0;
            while (row < row_count) : (row += 1) {
                const expected_label = expected_labels[row];
                if (expected_label >= class_count) return null;
                const weight_wide: U = @floatCast(row_weights[row]);
                if (weight_wide < 0) return null;
                if (weight_wide == 0) continue;

                const row_logits = logits[row * class_count ..][0..class_count];
                var max_value: U = @floatCast(row_logits[0]);
                var i: usize = 0;
                while (i + lanes <= class_count) : (i += lanes) {
                    max_value = @max(max_value, load(row_logits[i..]).cast(U).reduceMax());
                }
                while (i < class_count) : (i += 1) {
                    max_value = @max(max_value, @as(U, @floatCast(row_logits[i])));
                }

                var exp_sum: U = 0;
                i = 0;
                while (i + lanes <= class_count) : (i += lanes) {
                    exp_sum += load(row_logits[i..]).cast(U).sub(Vec(U, lanes).splat(max_value)).exp().reduceAdd();
                }
                while (i < class_count) : (i += 1) {
                    exp_sum += @exp(@as(U, @floatCast(row_logits[i])) - max_value);
                }

                const log_sum_exp = max_value + @log(exp_sum);
                const loss = (log_sum_exp - @as(U, @floatCast(row_logits[expected_label]))) * weight_wide;
                const next = total_loss + loss;
                if (@abs(total_loss) >= @abs(loss)) {
                    correction += (total_loss - next) + loss;
                } else {
                    correction += (loss - next) + total_loss;
                }
                total_loss = next;
                weight_sum += weight_wide;
            }
            if (weight_sum == 0) return null;
            return (total_loss + correction) / weight_sum;
        }

        /// Kullback-Leibler divergence `sum(p * log(p / q))`.
        ///
        /// Zero `p` values contribute zero. Returns null for empty input,
        /// insufficient `q` length, negative `p`, or non-positive `q` where
        /// `p` is positive.
        pub inline fn klDivergenceSliceAs(p_values: []const T, q_values: []const T, comptime U: type) ?U {
            comptime requireFloatLane(T, "klDivergenceSliceAs");
            comptime requireFloatLane(U, "klDivergenceSliceAs");
            if (p_values.len == 0 or q_values.len < p_values.len) return null;

            var sum: U = 0;
            var correction: U = 0;
            for (p_values, q_values[0..p_values.len]) |p, q| {
                if (p < 0) return null;
                if (p == 0) continue;
                if (q <= 0) return null;
                const p_wide: U = @floatCast(p);
                const q_wide: U = @floatCast(q);
                const value = p_wide * @log(p_wide / q_wide);
                const next = sum + value;
                if (@abs(sum) >= @abs(value)) {
                    correction += (sum - next) + value;
                } else {
                    correction += (value - next) + sum;
                }
                sum = next;
            }
            return sum + correction;
        }

        /// Numerically stable sigmoid over a floating-point slice.
        ///
        /// Uses separate positive/negative scalar branches for the tail to
        /// avoid overflow for large negative values.
        pub inline fn sigmoidSlice(input: []const T, output: []T) usize {
            comptime requireFloatLane(T, "sigmoidSlice");
            std.debug.assert(output.len >= input.len);
            const one_v = splat(1);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const x = load(input[i..]);
                one_v.div(one_v.add(x.neg().exp())).store(output[i..]);
            }
            while (i < input.len) : (i += 1) {
                const x = input[i];
                output[i] = if (x >= 0) blk: {
                    const z = @exp(-x);
                    break :blk 1 / (1 + z);
                } else blk: {
                    const z = @exp(x);
                    break :blk z / (1 + z);
                };
            }
            return input.len;
        }

        pub inline fn sigmoidSliceChecked(input: []const T, output: []T) ?usize {
            comptime requireFloatLane(T, "sigmoidSliceChecked");
            if (output.len < input.len) return null;
            return sigmoidSlice(input, output);
        }

        /// Numerically stable row-wise sigmoid over a flat row-major matrix.
        ///
        /// Sigmoid is element-wise, but this helper validates row-major shape
        /// so ML pipelines can keep the same checked row API shape as softmax,
        /// log-softmax, and per-row normalization helpers.
        pub inline fn sigmoidRowsSlice(input: []const T, dimension: usize, output: []T) usize {
            comptime requireFloatLane(T, "sigmoidRowsSlice");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            std.debug.assert(output.len >= input.len);
            return sigmoidSlice(input, output);
        }

        pub inline fn sigmoidRowsSliceChecked(input: []const T, dimension: usize, output: []T) ?usize {
            comptime requireFloatLane(T, "sigmoidRowsSliceChecked");
            if (dimension == 0 or input.len == 0 or input.len % dimension != 0) return 0;
            if (output.len < input.len) return null;
            return sigmoidRowsSlice(input, dimension, output);
        }

        pub inline fn filterSlice(input: []const T, output: []T, comptime predicate: fn (T) bool) usize {
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const compressed = load(input[i..]).filter(predicate, zeroScalar(T));
                std.debug.assert(output.len >= written + compressed.count);
                compressed.vector.storeN(output[written..], compressed.count);
                written += compressed.count;
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    std.debug.assert(written < output.len);
                    output[written] = input[i];
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn filterSliceChecked(input: []const T, output: []T, comptime predicate: fn (T) bool) ?usize {
            const needed = countSliceWhere(input, predicate);
            if (output.len < needed) return null;
            return filterSlice(input, output, predicate);
        }

        inline fn filterSliceRange(input: []const T, output: []T, lo: T, hi: T, comptime closed: bool) usize {
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const compressed = v.compress(rangeMask(v, lo, hi, closed), zeroScalar(T));
                std.debug.assert(output.len >= written + compressed.count);
                compressed.vector.storeN(output[written..], compressed.count);
                written += compressed.count;
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) {
                    std.debug.assert(written < output.len);
                    output[written] = input[i];
                    written += 1;
                }
            }
            return written;
        }

        inline fn filterSliceRangeChecked(input: []const T, output: []T, lo: T, hi: T, comptime closed: bool) ?usize {
            const needed = if (closed) countSliceInClosedRange(input, lo, hi) else countSliceInRange(input, lo, hi);
            if (output.len < needed) return null;
            return filterSliceRange(input, output, lo, hi, closed);
        }

        pub inline fn filterSliceInRange(input: []const T, output: []T, lo: T, hi: T) usize {
            return filterSliceRange(input, output, lo, hi, false);
        }

        pub inline fn filterSliceInRangeChecked(input: []const T, output: []T, lo: T, hi: T) ?usize {
            return filterSliceRangeChecked(input, output, lo, hi, false);
        }

        pub inline fn filterSliceInClosedRange(input: []const T, output: []T, lo: T, hi: T) usize {
            return filterSliceRange(input, output, lo, hi, true);
        }

        pub inline fn filterSliceInClosedRangeChecked(input: []const T, output: []T, lo: T, hi: T) ?usize {
            return filterSliceRangeChecked(input, output, lo, hi, true);
        }

        pub inline fn mapFilterSlice(input: []const T, output: []T, comptime f: fn (T) T, comptime predicate: fn (T) bool) usize {
            var written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const mapped = load(input[i..]).map(f);
                const compressed = mapped.filter(predicate, zeroScalar(T));
                std.debug.assert(output.len >= written + compressed.count);
                compressed.vector.storeN(output[written..], compressed.count);
                written += compressed.count;
            }
            while (i < input.len) : (i += 1) {
                const mapped = f(input[i]);
                if (predicate(mapped)) {
                    std.debug.assert(written < output.len);
                    output[written] = mapped;
                    written += 1;
                }
            }
            return written;
        }

        pub inline fn mapFilterSliceChecked(input: []const T, output: []T, comptime f: fn (T) T, comptime predicate: fn (T) bool) ?usize {
            var needed: usize = 0;
            for (input) |value| {
                if (predicate(f(value))) needed += 1;
            }
            if (output.len < needed) return null;
            return mapFilterSlice(input, output, f, predicate);
        }

        pub const PartitionCounts = struct {
            true_count: usize,
            false_count: usize,
        };

        pub inline fn partitionSlice(input: []const T, true_output: []T, false_output: []T, comptime predicate: fn (T) bool) PartitionCounts {
            var true_written: usize = 0;
            var false_written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = v.maskFrom(predicate);
                const selected = v.compress(mask, zeroScalar(T));
                const rejected = v.compress(mask.not(), zeroScalar(T));
                std.debug.assert(true_output.len >= true_written + selected.count);
                std.debug.assert(false_output.len >= false_written + rejected.count);
                selected.vector.storeN(true_output[true_written..], selected.count);
                rejected.vector.storeN(false_output[false_written..], rejected.count);
                true_written += selected.count;
                false_written += rejected.count;
            }
            while (i < input.len) : (i += 1) {
                if (predicate(input[i])) {
                    std.debug.assert(true_written < true_output.len);
                    true_output[true_written] = input[i];
                    true_written += 1;
                } else {
                    std.debug.assert(false_written < false_output.len);
                    false_output[false_written] = input[i];
                    false_written += 1;
                }
            }
            return .{
                .true_count = true_written,
                .false_count = false_written,
            };
        }

        pub inline fn partitionSliceChecked(input: []const T, true_output: []T, false_output: []T, comptime predicate: fn (T) bool) ?PartitionCounts {
            const true_count = countSliceWhere(input, predicate);
            const false_count = input.len - true_count;
            if (true_output.len < true_count or false_output.len < false_count) return null;
            return partitionSlice(input, true_output, false_output, predicate);
        }

        inline fn partitionSliceRange(input: []const T, true_output: []T, false_output: []T, lo: T, hi: T, comptime closed: bool) PartitionCounts {
            var true_written: usize = 0;
            var false_written: usize = 0;
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const v = load(input[i..]);
                const mask = rangeMask(v, lo, hi, closed);
                const selected = v.compress(mask, zeroScalar(T));
                const rejected = v.compress(mask.not(), zeroScalar(T));
                std.debug.assert(true_output.len >= true_written + selected.count);
                std.debug.assert(false_output.len >= false_written + rejected.count);
                selected.vector.storeN(true_output[true_written..], selected.count);
                rejected.vector.storeN(false_output[false_written..], rejected.count);
                true_written += selected.count;
                false_written += rejected.count;
            }
            while (i < input.len) : (i += 1) {
                if (scalarInRange(input[i], lo, hi, closed)) {
                    std.debug.assert(true_written < true_output.len);
                    true_output[true_written] = input[i];
                    true_written += 1;
                } else {
                    std.debug.assert(false_written < false_output.len);
                    false_output[false_written] = input[i];
                    false_written += 1;
                }
            }
            return .{
                .true_count = true_written,
                .false_count = false_written,
            };
        }

        inline fn partitionSliceRangeChecked(input: []const T, true_output: []T, false_output: []T, lo: T, hi: T, comptime closed: bool) ?PartitionCounts {
            const true_count = if (closed) countSliceInClosedRange(input, lo, hi) else countSliceInRange(input, lo, hi);
            const false_count = input.len - true_count;
            if (true_output.len < true_count or false_output.len < false_count) return null;
            return partitionSliceRange(input, true_output, false_output, lo, hi, closed);
        }

        pub inline fn partitionSliceInRange(input: []const T, true_output: []T, false_output: []T, lo: T, hi: T) PartitionCounts {
            return partitionSliceRange(input, true_output, false_output, lo, hi, false);
        }

        pub inline fn partitionSliceInRangeChecked(input: []const T, true_output: []T, false_output: []T, lo: T, hi: T) ?PartitionCounts {
            return partitionSliceRangeChecked(input, true_output, false_output, lo, hi, false);
        }

        pub inline fn partitionSliceInClosedRange(input: []const T, true_output: []T, false_output: []T, lo: T, hi: T) PartitionCounts {
            return partitionSliceRange(input, true_output, false_output, lo, hi, true);
        }

        pub inline fn partitionSliceInClosedRangeChecked(input: []const T, true_output: []T, false_output: []T, lo: T, hi: T) ?PartitionCounts {
            return partitionSliceRangeChecked(input, true_output, false_output, lo, hi, true);
        }

        pub inline fn sortSliceAsc(values: []T) void {
            var i: usize = 0;
            while (i + lanes <= values.len) : (i += lanes) {
                load(values[i..]).sortAsc().store(values[i..]);
            }
            if (i < values.len) {
                std.sort.insertion(T, values[i..], {}, std.sort.asc(T));
            }
            std.sort.insertion(T, values, {}, std.sort.asc(T));
        }

        pub inline fn sortSliceDesc(values: []T) void {
            var i: usize = 0;
            while (i + lanes <= values.len) : (i += lanes) {
                load(values[i..]).sortDesc().store(values[i..]);
            }
            if (i < values.len) {
                std.sort.insertion(T, values[i..], {}, std.sort.desc(T));
            }
            std.sort.insertion(T, values, {}, std.sort.desc(T));
        }

        pub inline fn runLengthEncodeSlice(input: []const T, values_output: []T, counts_output: []usize) usize {
            if (input.len == 0) return 0;
            var written: usize = 0;
            var current = input[0];
            var count: usize = 0;
            var i: usize = 0;
            while (i < input.len) {
                if (i + lanes <= input.len) {
                    const changes = load(input[i..]).ne(splat(current));
                    if (changes.firstTrue()) |lane_index| {
                        std.debug.assert(written < values_output.len);
                        std.debug.assert(written < counts_output.len);
                        values_output[written] = current;
                        counts_output[written] = count + lane_index;
                        written += 1;
                        i += lane_index;
                        current = input[i];
                        count = 0;
                    } else {
                        count += lanes;
                        i += lanes;
                    }
                } else if (input[i] == current) {
                    count += 1;
                    i += 1;
                } else {
                    std.debug.assert(written < values_output.len);
                    std.debug.assert(written < counts_output.len);
                    values_output[written] = current;
                    counts_output[written] = count;
                    written += 1;
                    current = input[i];
                    count = 0;
                }
            }
            std.debug.assert(written < values_output.len);
            std.debug.assert(written < counts_output.len);
            values_output[written] = current;
            counts_output[written] = count;
            return written + 1;
        }

        pub inline fn runLengthEncodeSliceChecked(input: []const T, values_output: []T, counts_output: []usize) ?usize {
            if (values_output.len < input.len or counts_output.len < input.len) return null;
            return runLengthEncodeSlice(input, values_output, counts_output);
        }

        pub const SortedRange = struct {
            start: usize,
            end: usize,

            pub inline fn len(self: SortedRange) usize {
                return self.end - self.start;
            }

            pub inline fn isEmpty(self: SortedRange) bool {
                return self.start == self.end;
            }
        };

        pub inline fn isSortedSliceAsc(input: []const T) bool {
            if (input.len < 2) return true;
            var previous = input[0];
            for (input[1..]) |value| {
                if (previous > value) return false;
                previous = value;
            }
            return true;
        }

        pub inline fn isSortedSliceDesc(input: []const T) bool {
            if (input.len < 2) return true;
            var previous = input[0];
            for (input[1..]) |value| {
                if (previous < value) return false;
                previous = value;
            }
            return true;
        }

        pub inline fn isStrictlySortedSliceAsc(input: []const T) bool {
            if (input.len < 2) return true;
            var previous = input[0];
            for (input[1..]) |value| {
                if (previous >= value) return false;
                previous = value;
            }
            return true;
        }

        pub inline fn isStrictlySortedSliceDesc(input: []const T) bool {
            if (input.len < 2) return true;
            var previous = input[0];
            for (input[1..]) |value| {
                if (previous <= value) return false;
                previous = value;
            }
            return true;
        }

        pub inline fn isSortedUniqueSliceAsc(input: []const T) bool {
            return isStrictlySortedSliceAsc(input);
        }

        pub inline fn isSortedUniqueSliceDesc(input: []const T) bool {
            return isStrictlySortedSliceDesc(input);
        }

        /// Returns the first index whose sorted value is greater than or equal
        /// to `needle`, or `input.len` when no such value exists.
        pub inline fn lowerBoundSortedSlice(input: []const T, needle: T) usize {
            const needle_v = splat(needle);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const candidates = load(input[i..]).ge(needle_v);
                if (candidates.firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] >= needle) return i;
            }
            return input.len;
        }

        /// Returns the first index whose sorted value is greater than `needle`,
        /// or `input.len` when no such value exists.
        pub inline fn upperBoundSortedSlice(input: []const T, needle: T) usize {
            const needle_v = splat(needle);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const candidates = load(input[i..]).gt(needle_v);
                if (candidates.firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] > needle) return i;
            }
            return input.len;
        }

        pub inline fn equalRangeSortedSlice(input: []const T, needle: T) SortedRange {
            const start = lowerBoundSortedSlice(input, needle);
            const end = start + upperBoundSortedSlice(input[start..], needle);
            return .{ .start = start, .end = end };
        }

        pub inline fn containsSortedSlice(input: []const T, needle: T) bool {
            const index = lowerBoundSortedSlice(input, needle);
            return index < input.len and input[index] == needle;
        }

        pub inline fn lowerBoundSortedSliceChecked(input: []const T, needle: T) ?usize {
            if (!isSortedSliceAsc(input)) return null;
            return lowerBoundSortedSlice(input, needle);
        }

        pub inline fn upperBoundSortedSliceChecked(input: []const T, needle: T) ?usize {
            if (!isSortedSliceAsc(input)) return null;
            return upperBoundSortedSlice(input, needle);
        }

        pub inline fn equalRangeSortedSliceChecked(input: []const T, needle: T) ?SortedRange {
            if (!isSortedSliceAsc(input)) return null;
            return equalRangeSortedSlice(input, needle);
        }

        pub inline fn containsSortedSliceChecked(input: []const T, needle: T) ?bool {
            if (!isSortedSliceAsc(input)) return null;
            return containsSortedSlice(input, needle);
        }

        /// Descending-order counterpart to `lowerBoundSortedSlice`.
        ///
        /// Returns the first index whose sorted value is less than or equal to
        /// `needle`, or `input.len` when no such value exists.
        pub inline fn lowerBoundSortedSliceDesc(input: []const T, needle: T) usize {
            const needle_v = splat(needle);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const candidates = load(input[i..]).le(needle_v);
                if (candidates.firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] <= needle) return i;
            }
            return input.len;
        }

        /// Descending-order counterpart to `upperBoundSortedSlice`.
        ///
        /// Returns the first index whose sorted value is less than `needle`, or
        /// `input.len` when no such value exists.
        pub inline fn upperBoundSortedSliceDesc(input: []const T, needle: T) usize {
            const needle_v = splat(needle);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                const candidates = load(input[i..]).lt(needle_v);
                if (candidates.firstTrue()) |lane_index| return i + lane_index;
            }
            while (i < input.len) : (i += 1) {
                if (input[i] < needle) return i;
            }
            return input.len;
        }

        pub inline fn equalRangeSortedSliceDesc(input: []const T, needle: T) SortedRange {
            const start = lowerBoundSortedSliceDesc(input, needle);
            const end = start + upperBoundSortedSliceDesc(input[start..], needle);
            return .{ .start = start, .end = end };
        }

        pub inline fn containsSortedSliceDesc(input: []const T, needle: T) bool {
            const index = lowerBoundSortedSliceDesc(input, needle);
            return index < input.len and input[index] == needle;
        }

        pub inline fn lowerBoundSortedSliceDescChecked(input: []const T, needle: T) ?usize {
            if (!isSortedSliceDesc(input)) return null;
            return lowerBoundSortedSliceDesc(input, needle);
        }

        pub inline fn upperBoundSortedSliceDescChecked(input: []const T, needle: T) ?usize {
            if (!isSortedSliceDesc(input)) return null;
            return upperBoundSortedSliceDesc(input, needle);
        }

        pub inline fn equalRangeSortedSliceDescChecked(input: []const T, needle: T) ?SortedRange {
            if (!isSortedSliceDesc(input)) return null;
            return equalRangeSortedSliceDesc(input, needle);
        }

        pub inline fn containsSortedSliceDescChecked(input: []const T, needle: T) ?bool {
            if (!isSortedSliceDesc(input)) return null;
            return containsSortedSliceDesc(input, needle);
        }

        /// Intersects two ascending sorted unique slices.
        ///
        /// Returns the number of values written to `output`.
        pub inline fn intersectSortedUniqueSlice(lhs: []const T, rhs: []const T, output: []T) usize {
            var lhs_index: usize = 0;
            var rhs_index: usize = 0;
            var written: usize = 0;
            while (lhs_index < lhs.len and rhs_index < rhs.len) {
                const lhs_value = lhs[lhs_index];
                const rhs_value = rhs[rhs_index];
                if (lhs_value == rhs_value) {
                    std.debug.assert(written < output.len);
                    output[written] = lhs_value;
                    written += 1;
                    lhs_index += 1;
                    rhs_index += 1;
                } else if (lhs_value < rhs_value) {
                    lhs_index += 1;
                } else {
                    rhs_index += 1;
                }
            }
            return written;
        }

        pub inline fn intersectSortedUniqueSliceChecked(lhs: []const T, rhs: []const T, output: []T) ?usize {
            if (!isSortedUniqueSliceAsc(lhs) or !isSortedUniqueSliceAsc(rhs)) return null;
            return intersectSortedUniqueSlice(lhs, rhs, output);
        }

        /// Unions two ascending sorted unique slices.
        ///
        /// Returns the number of values written to `output`.
        pub inline fn unionSortedUniqueSlice(lhs: []const T, rhs: []const T, output: []T) usize {
            var lhs_index: usize = 0;
            var rhs_index: usize = 0;
            var written: usize = 0;
            while (lhs_index < lhs.len and rhs_index < rhs.len) {
                const lhs_value = lhs[lhs_index];
                const rhs_value = rhs[rhs_index];
                const value = if (lhs_value == rhs_value) value: {
                    lhs_index += 1;
                    rhs_index += 1;
                    break :value lhs_value;
                } else if (lhs_value < rhs_value) value: {
                    lhs_index += 1;
                    break :value lhs_value;
                } else value: {
                    rhs_index += 1;
                    break :value rhs_value;
                };
                std.debug.assert(written < output.len);
                output[written] = value;
                written += 1;
            }
            while (lhs_index < lhs.len) : (lhs_index += 1) {
                std.debug.assert(written < output.len);
                output[written] = lhs[lhs_index];
                written += 1;
            }
            while (rhs_index < rhs.len) : (rhs_index += 1) {
                std.debug.assert(written < output.len);
                output[written] = rhs[rhs_index];
                written += 1;
            }
            return written;
        }

        pub inline fn unionSortedUniqueSliceChecked(lhs: []const T, rhs: []const T, output: []T) ?usize {
            if (!isSortedUniqueSliceAsc(lhs) or !isSortedUniqueSliceAsc(rhs)) return null;
            return unionSortedUniqueSlice(lhs, rhs, output);
        }

        /// Computes `lhs - rhs` for ascending sorted unique slices.
        ///
        /// Returns the number of values written to `output`.
        pub inline fn differenceSortedUniqueSlice(lhs: []const T, rhs: []const T, output: []T) usize {
            var lhs_index: usize = 0;
            var rhs_index: usize = 0;
            var written: usize = 0;
            while (lhs_index < lhs.len and rhs_index < rhs.len) {
                const lhs_value = lhs[lhs_index];
                const rhs_value = rhs[rhs_index];
                if (lhs_value == rhs_value) {
                    lhs_index += 1;
                    rhs_index += 1;
                } else if (lhs_value < rhs_value) {
                    std.debug.assert(written < output.len);
                    output[written] = lhs_value;
                    written += 1;
                    lhs_index += 1;
                } else {
                    rhs_index += 1;
                }
            }
            while (lhs_index < lhs.len) : (lhs_index += 1) {
                std.debug.assert(written < output.len);
                output[written] = lhs[lhs_index];
                written += 1;
            }
            return written;
        }

        pub inline fn differenceSortedUniqueSliceChecked(lhs: []const T, rhs: []const T, output: []T) ?usize {
            if (!isSortedUniqueSliceAsc(lhs) or !isSortedUniqueSliceAsc(rhs)) return null;
            return differenceSortedUniqueSlice(lhs, rhs, output);
        }

        /// Intersects two descending sorted unique slices.
        ///
        /// Returns the number of values written to `output`, preserving
        /// descending order.
        pub inline fn intersectSortedUniqueSliceDesc(lhs: []const T, rhs: []const T, output: []T) usize {
            var lhs_index: usize = 0;
            var rhs_index: usize = 0;
            var written: usize = 0;
            while (lhs_index < lhs.len and rhs_index < rhs.len) {
                const lhs_value = lhs[lhs_index];
                const rhs_value = rhs[rhs_index];
                if (lhs_value == rhs_value) {
                    std.debug.assert(written < output.len);
                    output[written] = lhs_value;
                    written += 1;
                    lhs_index += 1;
                    rhs_index += 1;
                } else if (lhs_value > rhs_value) {
                    lhs_index += 1;
                } else {
                    rhs_index += 1;
                }
            }
            return written;
        }

        pub inline fn intersectSortedUniqueSliceDescChecked(lhs: []const T, rhs: []const T, output: []T) ?usize {
            if (!isSortedUniqueSliceDesc(lhs) or !isSortedUniqueSliceDesc(rhs)) return null;
            return intersectSortedUniqueSliceDesc(lhs, rhs, output);
        }

        /// Unions two descending sorted unique slices.
        ///
        /// Returns the number of values written to `output`, preserving
        /// descending order.
        pub inline fn unionSortedUniqueSliceDesc(lhs: []const T, rhs: []const T, output: []T) usize {
            var lhs_index: usize = 0;
            var rhs_index: usize = 0;
            var written: usize = 0;
            while (lhs_index < lhs.len and rhs_index < rhs.len) {
                const lhs_value = lhs[lhs_index];
                const rhs_value = rhs[rhs_index];
                const value = if (lhs_value == rhs_value) value: {
                    lhs_index += 1;
                    rhs_index += 1;
                    break :value lhs_value;
                } else if (lhs_value > rhs_value) value: {
                    lhs_index += 1;
                    break :value lhs_value;
                } else value: {
                    rhs_index += 1;
                    break :value rhs_value;
                };
                std.debug.assert(written < output.len);
                output[written] = value;
                written += 1;
            }
            while (lhs_index < lhs.len) : (lhs_index += 1) {
                std.debug.assert(written < output.len);
                output[written] = lhs[lhs_index];
                written += 1;
            }
            while (rhs_index < rhs.len) : (rhs_index += 1) {
                std.debug.assert(written < output.len);
                output[written] = rhs[rhs_index];
                written += 1;
            }
            return written;
        }

        pub inline fn unionSortedUniqueSliceDescChecked(lhs: []const T, rhs: []const T, output: []T) ?usize {
            if (!isSortedUniqueSliceDesc(lhs) or !isSortedUniqueSliceDesc(rhs)) return null;
            return unionSortedUniqueSliceDesc(lhs, rhs, output);
        }

        /// Computes `lhs - rhs` for descending sorted unique slices.
        ///
        /// Returns the number of values written to `output`, preserving
        /// descending order.
        pub inline fn differenceSortedUniqueSliceDesc(lhs: []const T, rhs: []const T, output: []T) usize {
            var lhs_index: usize = 0;
            var rhs_index: usize = 0;
            var written: usize = 0;
            while (lhs_index < lhs.len and rhs_index < rhs.len) {
                const lhs_value = lhs[lhs_index];
                const rhs_value = rhs[rhs_index];
                if (lhs_value == rhs_value) {
                    lhs_index += 1;
                    rhs_index += 1;
                } else if (lhs_value > rhs_value) {
                    std.debug.assert(written < output.len);
                    output[written] = lhs_value;
                    written += 1;
                    lhs_index += 1;
                } else {
                    rhs_index += 1;
                }
            }
            while (lhs_index < lhs.len) : (lhs_index += 1) {
                std.debug.assert(written < output.len);
                output[written] = lhs[lhs_index];
                written += 1;
            }
            return written;
        }

        pub inline fn differenceSortedUniqueSliceDescChecked(lhs: []const T, rhs: []const T, output: []T) ?usize {
            if (!isSortedUniqueSliceDesc(lhs) or !isSortedUniqueSliceDesc(rhs)) return null;
            return differenceSortedUniqueSliceDesc(lhs, rhs, output);
        }

        /// Writes the unique values from an already-sorted slice.
        ///
        /// This is the value-only companion to `runLengthEncodeSlice`: it uses
        /// vector comparisons to skip complete equal runs and only writes the
        /// first value from each run. `output` may alias `input` for in-place
        /// sorted dedupe.
        pub inline fn uniqueSortedSlice(input: []const T, output: []T) usize {
            if (input.len == 0) return 0;
            std.debug.assert(output.len >= 1);
            var written: usize = 0;
            var current = input[0];
            output[written] = current;
            written += 1;

            var i: usize = 1;
            while (i < input.len) {
                if (i + lanes <= input.len) {
                    const changes = load(input[i..]).ne(splat(current));
                    if (changes.firstTrue()) |lane_index| {
                        i += lane_index;
                        current = input[i];
                        std.debug.assert(written < output.len);
                        output[written] = current;
                        written += 1;
                        if (lane_index == 0) i += 1;
                    } else {
                        i += lanes;
                    }
                } else if (input[i] == current) {
                    i += 1;
                } else {
                    current = input[i];
                    std.debug.assert(written < output.len);
                    output[written] = current;
                    written += 1;
                    i += 1;
                }
            }
            return written;
        }

        pub inline fn uniqueSortedSliceChecked(input: []const T, output: []T) ?usize {
            if (!isSortedSliceAsc(input)) return null;
            return uniqueSortedSlice(input, output);
        }

        /// Writes unique values from an already-descending sorted slice.
        ///
        /// This preserves descending order and supports in-place dedupe just
        /// like `uniqueSortedSlice`.
        pub inline fn uniqueSortedSliceDesc(input: []const T, output: []T) usize {
            return uniqueSortedSlice(input, output);
        }

        pub inline fn uniqueSortedSliceDescChecked(input: []const T, output: []T) ?usize {
            if (!isSortedSliceDesc(input)) return null;
            return uniqueSortedSliceDesc(input, output);
        }

        /// Sorts a copy of `input` in `scratch` and writes unique values.
        ///
        /// Returns the number of unique values written to `output`. This favors
        /// a Zig-style slice pipeline over Highway source compatibility and is
        /// useful for set-like analytics before histogram/group-by stages.
        pub inline fn uniqueSlice(input: []const T, scratch: []T, output: []T) usize {
            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);
            return uniqueSortedSlice(sorted, output);
        }

        /// Counts distinct values in an already-sorted slice.
        pub inline fn distinctCountSortedSlice(input: []const T) usize {
            if (input.len == 0) return 0;
            var count: usize = 1;
            var current = input[0];
            var i: usize = 1;
            while (i < input.len) {
                if (i + lanes <= input.len) {
                    const changes = load(input[i..]).ne(splat(current));
                    if (changes.firstTrue()) |lane_index| {
                        i += lane_index;
                        current = input[i];
                        count += 1;
                        if (lane_index == 0) i += 1;
                    } else {
                        i += lanes;
                    }
                } else if (input[i] == current) {
                    i += 1;
                } else {
                    current = input[i];
                    count += 1;
                    i += 1;
                }
            }
            return count;
        }

        pub inline fn distinctCountSortedSliceChecked(input: []const T) ?usize {
            if (!isSortedSliceAsc(input)) return null;
            return distinctCountSortedSlice(input);
        }

        /// Counts distinct values in an already-descending sorted slice.
        pub inline fn distinctCountSortedSliceDesc(input: []const T) usize {
            return distinctCountSortedSlice(input);
        }

        pub inline fn distinctCountSortedSliceDescChecked(input: []const T) ?usize {
            if (!isSortedSliceDesc(input)) return null;
            return distinctCountSortedSliceDesc(input);
        }

        /// Sorts a copy of `input` in `scratch` and returns the number of
        /// distinct values.
        pub inline fn distinctCountSlice(input: []const T, scratch: []T) usize {
            if (input.len == 0) return 0;
            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);
            return distinctCountSortedSlice(sorted);
        }

        /// Writes the smallest `k` values in ascending order.
        ///
        /// `scratch` receives temporary storage; `output` receives at most `k`
        /// values. Returns the number of values written.
        pub inline fn topKSliceAsc(input: []const T, scratch: []T, output: []T, k: usize) usize {
            std.debug.assert(scratch.len >= input.len);
            const count = @min(k, input.len);
            std.debug.assert(output.len >= count);
            if (count == 0) return 0;
            const sorted = if (shouldUsePartialTopKSort(input.len, count)) sorted: {
                partialTopKScratchAsc(input, scratch, count);
                break :sorted scratch[0..count];
            } else sorted: {
                @memcpy(scratch[0..input.len], input);
                const full_sorted = scratch[0..input.len];
                sortSliceAsc(full_sorted);
                break :sorted full_sorted;
            };
            @memcpy(output[0..count], sorted[0..count]);
            return count;
        }

        pub inline fn topKSliceAscChecked(input: []const T, scratch: []T, output: []T, k: usize) ?usize {
            const count = @min(k, input.len);
            if (scratch.len < input.len or output.len < count) return null;
            return topKSliceAsc(input, scratch, output, k);
        }

        /// Writes the largest `k` values in descending order.
        ///
        /// `scratch` receives temporary storage; `output` receives at most `k`
        /// values. Returns the number of values written.
        pub inline fn topKSliceDesc(input: []const T, scratch: []T, output: []T, k: usize) usize {
            std.debug.assert(scratch.len >= input.len);
            const count = @min(k, input.len);
            std.debug.assert(output.len >= count);
            if (count == 0) return 0;
            const sorted = if (shouldUsePartialTopKSort(input.len, count)) sorted: {
                partialTopKScratchDesc(input, scratch, count);
                break :sorted scratch[0..count];
            } else sorted: {
                @memcpy(scratch[0..input.len], input);
                const full_sorted = scratch[0..input.len];
                sortSliceDesc(full_sorted);
                break :sorted full_sorted;
            };
            @memcpy(output[0..count], sorted[0..count]);
            return count;
        }

        pub inline fn topKSliceDescChecked(input: []const T, scratch: []T, output: []T, k: usize) ?usize {
            const count = @min(k, input.len);
            if (scratch.len < input.len or output.len < count) return null;
            return topKSliceDesc(input, scratch, output, k);
        }

        inline fn shouldUsePartialTopKSort(input_len: usize, count: usize) bool {
            return count > 0 and count < input_len and count <= 64 and count <= input_len / 3;
        }

        inline fn partialTopKScratchAsc(input: []const T, scratch: []T, count: usize) void {
            std.debug.assert(count > 0);
            std.debug.assert(count < input.len);
            std.debug.assert(scratch.len >= count);
            @memcpy(scratch[0..count], input[0..count]);
            const top_values = scratch[0..count];
            sortSliceAsc(top_values);
            var candidate_index: usize = count;
            while (candidate_index < input.len) : (candidate_index += 1) {
                const candidate_value = input[candidate_index];
                if (candidate_value < top_values[count - 1]) {
                    var insert_at = count - 1;
                    while (insert_at > 0 and candidate_value < top_values[insert_at - 1]) : (insert_at -= 1) {
                        top_values[insert_at] = top_values[insert_at - 1];
                    }
                    top_values[insert_at] = candidate_value;
                }
            }
        }

        inline fn partialTopKScratchDesc(input: []const T, scratch: []T, count: usize) void {
            std.debug.assert(count > 0);
            std.debug.assert(count < input.len);
            std.debug.assert(scratch.len >= count);
            @memcpy(scratch[0..count], input[0..count]);
            const top_values = scratch[0..count];
            sortSliceDesc(top_values);
            var candidate_index: usize = count;
            while (candidate_index < input.len) : (candidate_index += 1) {
                const candidate_value = input[candidate_index];
                if (candidate_value > top_values[count - 1]) {
                    var insert_at = count - 1;
                    while (insert_at > 0 and candidate_value > top_values[insert_at - 1]) : (insert_at -= 1) {
                        top_values[insert_at] = top_values[insert_at - 1];
                    }
                    top_values[insert_at] = candidate_value;
                }
            }
        }

        const IndexSortContext = struct {
            values: []const T,

            fn lessAsc(ctx: @This(), lhs: usize, rhs: usize) bool {
                return ctx.values[lhs] < ctx.values[rhs];
            }

            fn lessDesc(ctx: @This(), lhs: usize, rhs: usize) bool {
                return ctx.values[lhs] > ctx.values[rhs];
            }
        };

        inline fn prepareIndexSort(input: []const T, scratch: []T, scratch_indexes: []usize) []usize {
            std.debug.assert(scratch.len >= input.len);
            std.debug.assert(scratch_indexes.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            for (scratch_indexes[0..input.len], 0..) |*index, i| index.* = i;
            return scratch_indexes[0..input.len];
        }

        inline fn sortIndexScratchAsc(scratch_values: []const T, scratch_indexes: []usize) void {
            std.sort.block(usize, scratch_indexes, IndexSortContext{ .values = scratch_values }, IndexSortContext.lessAsc);
        }

        inline fn sortIndexScratchDesc(scratch_values: []const T, scratch_indexes: []usize) void {
            std.sort.block(usize, scratch_indexes, IndexSortContext{ .values = scratch_values }, IndexSortContext.lessDesc);
        }

        inline fn shouldUsePartialTopKIndexSort(input_len: usize, count: usize) bool {
            return count > 0 and count < input_len and count <= 64 and count <= input_len / 3;
        }

        inline fn partialTopKIndexScratchAsc(scratch_values: []const T, scratch_indexes: []usize, count: usize) void {
            std.debug.assert(count > 0);
            std.debug.assert(count < scratch_values.len);
            std.debug.assert(scratch_indexes.len >= scratch_values.len);

            const top_indexes = scratch_indexes[0..count];
            sortIndexScratchAsc(scratch_values, top_indexes);
            var candidate_index: usize = count;
            while (candidate_index < scratch_values.len) : (candidate_index += 1) {
                const candidate_value = scratch_values[candidate_index];
                if (candidate_value < scratch_values[top_indexes[count - 1]]) {
                    var insert_at = count - 1;
                    while (insert_at > 0 and candidate_value < scratch_values[top_indexes[insert_at - 1]]) : (insert_at -= 1) {
                        top_indexes[insert_at] = top_indexes[insert_at - 1];
                    }
                    top_indexes[insert_at] = candidate_index;
                }
            }
        }

        inline fn partialTopKIndexScratchDesc(scratch_values: []const T, scratch_indexes: []usize, count: usize) void {
            std.debug.assert(count > 0);
            std.debug.assert(count < scratch_values.len);
            std.debug.assert(scratch_indexes.len >= scratch_values.len);

            const top_indexes = scratch_indexes[0..count];
            sortIndexScratchDesc(scratch_values, top_indexes);
            var candidate_index: usize = count;
            while (candidate_index < scratch_values.len) : (candidate_index += 1) {
                const candidate_value = scratch_values[candidate_index];
                if (candidate_value > scratch_values[top_indexes[count - 1]]) {
                    var insert_at = count - 1;
                    while (insert_at > 0 and candidate_value > scratch_values[top_indexes[insert_at - 1]]) : (insert_at -= 1) {
                        top_indexes[insert_at] = top_indexes[insert_at - 1];
                    }
                    top_indexes[insert_at] = candidate_index;
                }
            }
        }

        /// Writes indexes of the smallest `k` values in ascending value order.
        ///
        /// Ties keep earlier original indexes. `scratch` and `scratch_indexes`
        /// receive sortable copies of values and original indexes.
        pub inline fn topKSliceIndexesAsc(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize, k: usize) usize {
            const count = @min(k, input.len);
            std.debug.assert(output_indexes.len >= count);
            if (count == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            if (shouldUsePartialTopKIndexSort(input.len, count)) {
                partialTopKIndexScratchAsc(scratch[0..input.len], sorted_indexes, count);
            } else {
                sortIndexScratchAsc(scratch[0..input.len], sorted_indexes);
            }
            @memcpy(output_indexes[0..count], sorted_indexes[0..count]);
            return count;
        }

        pub inline fn topKSliceIndexesAscChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize, k: usize) ?usize {
            const count = @min(k, input.len);
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_indexes.len < count) return null;
            return topKSliceIndexesAsc(input, scratch, scratch_indexes, output_indexes, k);
        }

        /// Writes indexes of the largest `k` values in descending value order.
        ///
        /// Ties keep earlier original indexes.
        pub inline fn topKSliceIndexesDesc(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize, k: usize) usize {
            const count = @min(k, input.len);
            std.debug.assert(output_indexes.len >= count);
            if (count == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            if (shouldUsePartialTopKIndexSort(input.len, count)) {
                partialTopKIndexScratchDesc(scratch[0..input.len], sorted_indexes, count);
            } else {
                sortIndexScratchDesc(scratch[0..input.len], sorted_indexes);
            }
            @memcpy(output_indexes[0..count], sorted_indexes[0..count]);
            return count;
        }

        pub inline fn topKSliceIndexesDescChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize, k: usize) ?usize {
            const count = @min(k, input.len);
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_indexes.len < count) return null;
            return topKSliceIndexesDesc(input, scratch, scratch_indexes, output_indexes, k);
        }

        /// Writes every original index in ascending value order.
        ///
        /// Ties keep earlier original indexes. `scratch` receives a copy of
        /// `input`, while `scratch_indexes` receives the sortable index order.
        /// Returns `input.len`.
        pub inline fn argsortSliceAsc(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize) usize {
            std.debug.assert(output_indexes.len >= input.len);
            if (input.len == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            sortIndexScratchAsc(scratch[0..input.len], sorted_indexes);
            @memcpy(output_indexes[0..input.len], sorted_indexes);
            return input.len;
        }

        pub inline fn argsortSliceAscChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize) ?usize {
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_indexes.len < input.len) return null;
            return argsortSliceAsc(input, scratch, scratch_indexes, output_indexes);
        }

        /// Writes every original index in descending value order.
        ///
        /// Ties keep earlier original indexes. `scratch` receives a copy of
        /// `input`, while `scratch_indexes` receives the sortable index order.
        /// Returns `input.len`.
        pub inline fn argsortSliceDesc(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize) usize {
            std.debug.assert(output_indexes.len >= input.len);
            if (input.len == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            sortIndexScratchDesc(scratch[0..input.len], sorted_indexes);
            @memcpy(output_indexes[0..input.len], sorted_indexes);
            return input.len;
        }

        pub inline fn argsortSliceDescChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_indexes: []usize) ?usize {
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_indexes.len < input.len) return null;
            return argsortSliceDesc(input, scratch, scratch_indexes, output_indexes);
        }

        /// Gathers `input[indexes[i]]` into `output[i]`.
        ///
        /// This is the slice-level companion to lane `gather` and composes
        /// with `argsortSliceAsc`/`argsortSliceDesc` without heap allocation.
        /// `output` must have room for `indexes.len` values and must not alias
        /// `input` unless the caller has proven that the order is safe.
        /// Returns `indexes.len`.
        pub inline fn gatherSliceByIndexes(input: []const T, indexes: []const usize, output: []T) usize {
            std.debug.assert(output.len >= indexes.len);
            var i: usize = 0;
            while (i + lanes <= indexes.len) : (i += lanes) {
                var index_values: [lanes]usize = undefined;
                @memcpy(index_values[0..], indexes[i..][0..lanes]);
                const index_v: IndexVector = index_values;
                gather(input, index_v).store(output[i..]);
            }
            while (i < indexes.len) : (i += 1) {
                std.debug.assert(indexes[i] < input.len);
                output[i] = input[indexes[i]];
            }
            return indexes.len;
        }

        pub inline fn gatherSliceByIndexesChecked(input: []const T, indexes: []const usize, output: []T) ?usize {
            if (output.len < indexes.len) return null;
            for (indexes) |index| {
                if (index >= input.len) return null;
            }
            return gatherSliceByIndexes(input, indexes, output);
        }

        /// Scatters `input[i]` into `output[indexes[i]]`.
        ///
        /// This is the slice-level companion to lane `scatter` and can invert
        /// a gathered argsort order when paired with the same index list.
        /// `indexes` must have room for every input value. Returns `input.len`.
        pub inline fn scatterSliceByIndexes(input: []const T, indexes: []const usize, output: []T) usize {
            std.debug.assert(indexes.len >= input.len);
            var i: usize = 0;
            while (i + lanes <= input.len) : (i += lanes) {
                var index_values: [lanes]usize = undefined;
                @memcpy(index_values[0..], indexes[i..][0..lanes]);
                const index_v: IndexVector = index_values;
                load(input[i..]).scatter(output, index_v);
            }
            while (i < input.len) : (i += 1) {
                std.debug.assert(indexes[i] < output.len);
                output[indexes[i]] = input[i];
            }
            return input.len;
        }

        pub inline fn scatterSliceByIndexesChecked(input: []const T, indexes: []const usize, output: []T) ?usize {
            if (indexes.len < input.len) return null;
            for (indexes[0..input.len]) |index| {
                if (index >= output.len) return null;
            }
            return scatterSliceByIndexes(input, indexes, output);
        }

        /// Returns true when `indexes` is a permutation of `0..indexes.len`.
        ///
        /// `scratch_seen` receives temporary boolean marks and must have room
        /// for `indexes.len` entries. This provides a safe preflight check for
        /// permutation pipelines before using assert-based helpers.
        pub inline fn isIndexPermutation(indexes: []const usize, scratch_seen: []bool) bool {
            std.debug.assert(scratch_seen.len >= indexes.len);
            const seen = scratch_seen[0..indexes.len];
            @memset(seen, false);
            for (indexes) |index| {
                if (index >= indexes.len or seen[index]) return false;
                seen[index] = true;
            }
            return true;
        }

        /// Inverts a permutation of indexes.
        ///
        /// For each `rank`, writes `output_inverse_indexes[indexes[rank]] =
        /// rank`. `indexes` must be a permutation of `0..indexes.len`.
        /// Returns `indexes.len`.
        pub inline fn invertIndexPermutation(indexes: []const usize, output_inverse_indexes: []usize) usize {
            std.debug.assert(output_inverse_indexes.len >= indexes.len);
            for (indexes, 0..) |original_index, rank| {
                std.debug.assert(original_index < indexes.len);
                output_inverse_indexes[original_index] = rank;
            }
            return indexes.len;
        }

        /// Checked version of `invertIndexPermutation`.
        ///
        /// Returns null when `indexes` is not a permutation of
        /// `0..indexes.len`; otherwise writes the inverse permutation and
        /// returns `indexes.len`.
        pub inline fn invertIndexPermutationChecked(indexes: []const usize, scratch_seen: []bool, output_inverse_indexes: []usize) ?usize {
            std.debug.assert(scratch_seen.len >= indexes.len);
            std.debug.assert(output_inverse_indexes.len >= indexes.len);
            const seen = scratch_seen[0..indexes.len];
            @memset(seen, false);
            for (indexes, 0..) |original_index, rank| {
                if (original_index >= indexes.len or seen[original_index]) return null;
                seen[original_index] = true;
                output_inverse_indexes[original_index] = rank;
            }
            return indexes.len;
        }

        /// Composes two index maps as `outer[inner[i]]`.
        ///
        /// When both inputs are permutations of equal length, the output is
        /// also a permutation. Returns `inner.len`.
        pub inline fn composeIndexMaps(outer: []const usize, inner: []const usize, output_indexes: []usize) usize {
            std.debug.assert(output_indexes.len >= inner.len);
            for (inner, output_indexes[0..inner.len]) |inner_index, *dest| {
                std.debug.assert(inner_index < outer.len);
                dest.* = outer[inner_index];
            }
            return inner.len;
        }

        /// Checked permutation-specialized version of `composeIndexMaps`.
        ///
        /// Returns null unless `outer` and `inner` are same-length
        /// permutations, otherwise writes `outer[inner[i]]` and returns
        /// `inner.len`.
        pub inline fn composeIndexPermutationsChecked(
            outer: []const usize,
            inner: []const usize,
            scratch_seen: []bool,
            output_indexes: []usize,
        ) ?usize {
            if (outer.len != inner.len) return null;
            if (!isIndexPermutation(outer, scratch_seen)) return null;
            if (!isIndexPermutation(inner, scratch_seen)) return null;
            return composeIndexMaps(outer, inner, output_indexes);
        }

        /// Writes each element's stable ordinal rank in ascending value order.
        ///
        /// `output_ranks[original_index]` receives the zero-based sorted
        /// position. Equal values keep earlier original indexes first.
        /// Returns `input.len`.
        pub inline fn rankSliceAsc(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) usize {
            std.debug.assert(output_ranks.len >= input.len);
            if (input.len == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            sortIndexScratchAsc(scratch[0..input.len], sorted_indexes);
            for (sorted_indexes, 0..) |original_index, rank| {
                output_ranks[original_index] = rank;
            }
            return input.len;
        }

        pub inline fn rankSliceAscChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) ?usize {
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_ranks.len < input.len) return null;
            return rankSliceAsc(input, scratch, scratch_indexes, output_ranks);
        }

        /// Writes each element's stable ordinal rank in descending value order.
        ///
        /// `output_ranks[original_index]` receives the zero-based sorted
        /// position. Equal values keep earlier original indexes first.
        /// Returns `input.len`.
        pub inline fn rankSliceDesc(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) usize {
            std.debug.assert(output_ranks.len >= input.len);
            if (input.len == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            sortIndexScratchDesc(scratch[0..input.len], sorted_indexes);
            for (sorted_indexes, 0..) |original_index, rank| {
                output_ranks[original_index] = rank;
            }
            return input.len;
        }

        pub inline fn rankSliceDescChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) ?usize {
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_ranks.len < input.len) return null;
            return rankSliceDesc(input, scratch, scratch_indexes, output_ranks);
        }

        /// Writes dense ascending ranks by value.
        ///
        /// Equal values share the same zero-based rank; the rank increases only
        /// when the sorted value changes. Returns `input.len`.
        pub inline fn denseRankSliceAsc(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) usize {
            std.debug.assert(output_ranks.len >= input.len);
            if (input.len == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            sortIndexScratchAsc(scratch[0..input.len], sorted_indexes);
            var dense_rank: usize = 0;
            var previous = scratch[sorted_indexes[0]];
            output_ranks[sorted_indexes[0]] = dense_rank;
            for (sorted_indexes[1..]) |original_index| {
                const value = scratch[original_index];
                if (value != previous) {
                    dense_rank += 1;
                    previous = value;
                }
                output_ranks[original_index] = dense_rank;
            }
            return input.len;
        }

        pub inline fn denseRankSliceAscChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) ?usize {
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_ranks.len < input.len) return null;
            return denseRankSliceAsc(input, scratch, scratch_indexes, output_ranks);
        }

        /// Writes dense descending ranks by value.
        ///
        /// Equal values share the same zero-based rank; the rank increases only
        /// when the sorted value changes. Returns `input.len`.
        pub inline fn denseRankSliceDesc(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) usize {
            std.debug.assert(output_ranks.len >= input.len);
            if (input.len == 0) return 0;
            const sorted_indexes = prepareIndexSort(input, scratch, scratch_indexes);
            sortIndexScratchDesc(scratch[0..input.len], sorted_indexes);
            var dense_rank: usize = 0;
            var previous = scratch[sorted_indexes[0]];
            output_ranks[sorted_indexes[0]] = dense_rank;
            for (sorted_indexes[1..]) |original_index| {
                const value = scratch[original_index];
                if (value != previous) {
                    dense_rank += 1;
                    previous = value;
                }
                output_ranks[original_index] = dense_rank;
            }
            return input.len;
        }

        pub inline fn denseRankSliceDescChecked(input: []const T, scratch: []T, scratch_indexes: []usize, output_ranks: []usize) ?usize {
            if (scratch.len < input.len or scratch_indexes.len < input.len or output_ranks.len < input.len) return null;
            return denseRankSliceDesc(input, scratch, scratch_indexes, output_ranks);
        }

        pub const Mode = struct {
            value: T,
            count: usize,
        };

        /// Returns the most frequent value from an already-sorted slice.
        ///
        /// Ties are resolved by the first run in the sorted order, so ascending
        /// inputs choose the smallest tied value.
        pub inline fn modeSortedSlice(input: []const T) ?Mode {
            if (input.len == 0) return null;

            var best_value = input[0];
            var best_count: usize = 0;
            var current = input[0];
            var current_count: usize = 0;

            for (input) |value| {
                if (value == current) {
                    current_count += 1;
                } else {
                    if (current_count > best_count) {
                        best_value = current;
                        best_count = current_count;
                    }
                    current = value;
                    current_count = 1;
                }
            }
            if (current_count > best_count) {
                best_value = current;
                best_count = current_count;
            }
            return .{ .value = best_value, .count = best_count };
        }

        pub inline fn modeSortedSliceChecked(input: []const T) ?Mode {
            if (!isSortedSliceAsc(input)) return null;
            return modeSortedSlice(input);
        }

        /// Descending-order counterpart to `modeSortedSlice`.
        ///
        /// Ties are resolved by the first run in descending order, so
        /// descending inputs choose the largest tied value.
        pub inline fn modeSortedSliceDesc(input: []const T) ?Mode {
            return modeSortedSlice(input);
        }

        pub inline fn modeSortedSliceDescChecked(input: []const T) ?Mode {
            if (!isSortedSliceDesc(input)) return null;
            return modeSortedSliceDesc(input);
        }

        /// Sorts a copy of `input` in `scratch` and returns the most frequent
        /// value. Ties are resolved by ascending value after sorting.
        pub inline fn modeSlice(input: []const T, scratch: []T) ?Mode {
            if (input.len == 0) return null;
            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);
            return modeSortedSlice(sorted);
        }

        pub inline fn modeSliceChecked(input: []const T, scratch: []T) ?Mode {
            if (scratch.len < input.len) return null;
            return modeSlice(input, scratch);
        }

        /// Returns the `rank`-th smallest value using caller scratch storage.
        ///
        /// Rank is zero-based. Returns null when `rank >= input.len`.
        pub inline fn selectSliceRank(input: []const T, scratch: []T, rank: usize) ?T {
            if (rank >= input.len) return null;
            std.debug.assert(scratch.len >= input.len);
            const low_count = rank + 1;
            if (shouldUsePartialTopKSort(input.len, low_count)) {
                partialTopKScratchAsc(input, scratch, low_count);
                return scratch[rank];
            }
            const high_count = input.len - rank;
            if (shouldUsePartialTopKSort(input.len, high_count)) {
                partialTopKScratchDesc(input, scratch, high_count);
                return scratch[high_count - 1];
            }
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);
            return sorted[rank];
        }

        pub inline fn selectSliceRankChecked(input: []const T, scratch: []T, rank: usize) ?T {
            if (scratch.len < input.len) return null;
            return selectSliceRank(input, scratch, rank);
        }

        /// Lower median for a slice, i.e. rank `(len - 1) / 2`.
        pub inline fn medianLowerSlice(input: []const T, scratch: []T) ?T {
            if (input.len == 0) return null;
            return selectSliceRank(input, scratch, (input.len - 1) / 2);
        }

        pub inline fn medianLowerSliceChecked(input: []const T, scratch: []T) ?T {
            if (scratch.len < input.len) return null;
            return medianLowerSlice(input, scratch);
        }

        /// Upper median for a slice, i.e. rank `len / 2`.
        pub inline fn medianUpperSlice(input: []const T, scratch: []T) ?T {
            if (input.len == 0) return null;
            return selectSliceRank(input, scratch, input.len / 2);
        }

        pub inline fn medianUpperSliceChecked(input: []const T, scratch: []T) ?T {
            if (scratch.len < input.len) return null;
            return medianUpperSlice(input, scratch);
        }

        /// Interpolated median for numeric slices.
        ///
        /// Returns the 0.5 quantile as `U`, so even-length integer slices can
        /// return fractional medians instead of forcing a lower/upper choice.
        pub inline fn medianInterpolatedSliceAs(input: []const T, scratch: []T, comptime U: type) ?U {
            return quantileInterpolatedSliceAs(input, scratch, 1, 2, U);
        }

        pub inline fn medianInterpolatedSliceCheckedAs(input: []const T, scratch: []T, comptime U: type) ?U {
            if (scratch.len < input.len) return null;
            return medianInterpolatedSliceAs(input, scratch, U);
        }

        /// Discrete quantile for a slice using rank
        /// `floor((len - 1) * numerator / denominator)`.
        ///
        /// Returns null for empty input or denominator zero. This keeps the API
        /// integer-only and deterministic for both int and float lanes.
        pub inline fn quantileLowerSlice(input: []const T, scratch: []T, numerator: usize, denominator: usize) ?T {
            if (input.len == 0 or denominator == 0) return null;
            const rank = ((input.len - 1) * numerator) / denominator;
            return selectSliceRank(input, scratch, @min(rank, input.len - 1));
        }

        pub inline fn quantileLowerSliceChecked(input: []const T, scratch: []T, numerator: usize, denominator: usize) ?T {
            if (scratch.len < input.len) return null;
            return quantileLowerSlice(input, scratch, numerator, denominator);
        }

        /// Discrete quantile for a slice using rank
        /// `ceil((len - 1) * numerator / denominator)`.
        ///
        /// Returns null for empty input or denominator zero.
        pub inline fn quantileUpperSlice(input: []const T, scratch: []T, numerator: usize, denominator: usize) ?T {
            if (input.len == 0 or denominator == 0) return null;
            const span = input.len - 1;
            const product = span * numerator;
            const rank = (product + denominator - 1) / denominator;
            return selectSliceRank(input, scratch, @min(rank, span));
        }

        pub inline fn quantileUpperSliceChecked(input: []const T, scratch: []T, numerator: usize, denominator: usize) ?T {
            if (scratch.len < input.len) return null;
            return quantileUpperSlice(input, scratch, numerator, denominator);
        }

        /// Linearly interpolated quantile for numeric slices.
        ///
        /// Uses rank `(len - 1) * numerator / denominator`; when the rank is
        /// fractional, returns the linear interpolation between neighboring
        /// sorted values as `U`. Numerators greater than the denominator clamp
        /// to the maximum value.
        pub inline fn quantileInterpolatedSliceAs(input: []const T, scratch: []T, numerator: usize, denominator: usize, comptime U: type) ?U {
            comptime requireFloatLane(U, "quantileInterpolatedSliceAs");
            if (input.len == 0 or denominator == 0) return null;
            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);

            const span = input.len - 1;
            if (span == 0) return castScalar(U, sorted[0]);

            const span_wide: u128 = @intCast(span);
            const denominator_wide: u128 = @intCast(denominator);
            const product: u128 = span_wide * @as(u128, @intCast(numerator));
            if (product >= span_wide * denominator_wide) {
                return castScalar(U, sorted[span]);
            }

            const lower_index: usize = @intCast(product / denominator_wide);
            const remainder = product % denominator_wide;
            if (remainder == 0) return castScalar(U, sorted[lower_index]);

            const lower = castScalar(U, sorted[lower_index]);
            const upper = castScalar(U, sorted[lower_index + 1]);
            const fraction = @as(U, @floatFromInt(remainder)) / @as(U, @floatFromInt(denominator_wide));
            return lower + (upper - lower) * fraction;
        }

        pub inline fn quantileInterpolatedSliceCheckedAs(input: []const T, scratch: []T, numerator: usize, denominator: usize, comptime U: type) ?U {
            if (scratch.len < input.len) return null;
            return quantileInterpolatedSliceAs(input, scratch, numerator, denominator, U);
        }

        /// Interquartile range, `Q3 - Q1`, using interpolated quartiles.
        pub inline fn interquartileRangeSliceAs(input: []const T, scratch: []T, comptime U: type) ?U {
            comptime requireFloatLane(U, "interquartileRangeSliceAs");
            const q1 = quantileInterpolatedSliceAs(input, scratch, 1, 4, U) orelse return null;
            const q3 = quantileInterpolatedSliceAs(input, scratch, 3, 4, U) orelse return null;
            return q3 - q1;
        }

        pub inline fn interquartileRangeSliceCheckedAs(input: []const T, scratch: []T, comptime U: type) ?U {
            if (scratch.len < input.len) return null;
            return interquartileRangeSliceAs(input, scratch, U);
        }

        /// Mean after dropping `trim_each_tail` sorted values from each tail.
        pub inline fn trimmedMeanSliceAs(input: []const T, scratch: []T, trim_each_tail: usize, comptime U: type) ?U {
            comptime requireFloatLane(U, "trimmedMeanSliceAs");
            if (input.len == 0) return null;
            if (trim_each_tail > (input.len - 1) / 2) return null;
            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);

            const start = trim_each_tail;
            const end = input.len - trim_each_tail;
            var sum: U = 0;
            for (sorted[start..end]) |value| sum += castScalar(U, value);
            return sum / @as(U, @floatFromInt(end - start));
        }

        pub inline fn trimmedMeanSliceCheckedAs(input: []const T, scratch: []T, trim_each_tail: usize, comptime U: type) ?U {
            if (scratch.len < input.len) return null;
            return trimmedMeanSliceAs(input, scratch, trim_each_tail, U);
        }

        /// Mean after clamping the lowest/highest `trim_each_tail` sorted
        /// values to their nearest retained boundary.
        pub inline fn winsorizedMeanSliceAs(input: []const T, scratch: []T, trim_each_tail: usize, comptime U: type) ?U {
            comptime requireFloatLane(U, "winsorizedMeanSliceAs");
            if (input.len == 0) return null;
            if (trim_each_tail > (input.len - 1) / 2) return null;

            if (trim_each_tail == 0) {
                var sum: U = 0;
                for (input) |value| sum += castScalar(U, value);
                return sum / @as(U, @floatFromInt(input.len));
            }

            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);

            const low = castScalar(U, sorted[trim_each_tail]);
            const high = castScalar(U, sorted[input.len - 1 - trim_each_tail]);
            var sum = (low + high) * @as(U, @floatFromInt(trim_each_tail));
            for (sorted[trim_each_tail .. input.len - trim_each_tail]) |value| sum += castScalar(U, value);
            return sum / @as(U, @floatFromInt(input.len));
        }

        pub inline fn winsorizedMeanSliceCheckedAs(input: []const T, scratch: []T, trim_each_tail: usize, comptime U: type) ?U {
            if (scratch.len < input.len) return null;
            return winsorizedMeanSliceAs(input, scratch, trim_each_tail, U);
        }

        /// Median absolute deviation around the interpolated median.
        pub inline fn medianAbsoluteDeviationSliceAs(input: []const T, scratch: []T, comptime U: type, deviation_scratch: []U) ?U {
            comptime requireFloatLane(U, "medianAbsoluteDeviationSliceAs");
            if (input.len == 0) return null;
            std.debug.assert(scratch.len >= input.len);
            std.debug.assert(deviation_scratch.len >= input.len);

            const median = medianInterpolatedSliceAs(input, scratch, U) orelse return null;
            const deviations = deviation_scratch[0..input.len];
            for (input, deviations) |value, *dest| {
                dest.* = @abs(castScalar(U, value) - median);
            }

            const Less = struct {
                fn less(_: void, lhs: U, rhs: U) bool {
                    return lhs < rhs;
                }
            };
            std.sort.block(U, deviations, {}, Less.less);

            const mid = deviations.len / 2;
            if (deviations.len % 2 == 1) return deviations[mid];
            return (deviations[mid - 1] + deviations[mid]) / @as(U, 2);
        }

        pub inline fn medianAbsoluteDeviationSliceCheckedAs(input: []const T, scratch: []T, comptime U: type, deviation_scratch: []U) ?U {
            if (scratch.len < input.len or deviation_scratch.len < input.len) return null;
            return medianAbsoluteDeviationSliceAs(input, scratch, U, deviation_scratch);
        }

        pub inline fn histogramSlice(input: []const T, scratch: []T, values_output: []T, counts_output: []usize) usize {
            std.debug.assert(scratch.len >= input.len);
            @memcpy(scratch[0..input.len], input);
            const sorted = scratch[0..input.len];
            sortSliceAsc(sorted);
            return runLengthEncodeSlice(sorted, values_output, counts_output);
        }

        pub inline fn histogramSliceChecked(input: []const T, scratch: []T, values_output: []T, counts_output: []usize) ?usize {
            if (scratch.len < input.len or values_output.len < input.len or counts_output.len < input.len) return null;
            return histogramSlice(input, scratch, values_output, counts_output);
        }

        pub inline fn runLengthSumSliceAs(
            comptime U: type,
            sorted_keys: []const T,
            values: []const T,
            key_output: []T,
            sum_output: []U,
        ) usize {
            requireLaneType(U);
            std.debug.assert(values.len >= sorted_keys.len);
            if (sorted_keys.len == 0) return 0;

            var written: usize = 0;
            var current = sorted_keys[0];
            var sum: U = 0;
            var i: usize = 0;
            while (i < sorted_keys.len) {
                if (i + lanes <= sorted_keys.len) {
                    const keys_v = load(sorted_keys[i..]);
                    const changes = keys_v.ne(splat(current));
                    if (changes.firstTrue()) |lane_index| {
                        var j = i;
                        while (j < i + lane_index) : (j += 1) {
                            sum += castScalar(U, values[j]);
                        }
                        std.debug.assert(written < key_output.len);
                        std.debug.assert(written < sum_output.len);
                        key_output[written] = current;
                        sum_output[written] = sum;
                        written += 1;
                        i += lane_index;
                        current = sorted_keys[i];
                        sum = 0;
                    } else {
                        sum += load(values[i..]).reduceAddAs(U);
                        i += lanes;
                    }
                } else if (sorted_keys[i] == current) {
                    sum += castScalar(U, values[i]);
                    i += 1;
                } else {
                    std.debug.assert(written < key_output.len);
                    std.debug.assert(written < sum_output.len);
                    key_output[written] = current;
                    sum_output[written] = sum;
                    written += 1;
                    current = sorted_keys[i];
                    sum = castScalar(U, values[i]);
                    i += 1;
                }
            }
            std.debug.assert(written < key_output.len);
            std.debug.assert(written < sum_output.len);
            key_output[written] = current;
            sum_output[written] = sum;
            return written + 1;
        }

        pub inline fn runLengthSumSliceCheckedAs(
            comptime U: type,
            sorted_keys: []const T,
            values: []const T,
            key_output: []T,
            sum_output: []U,
        ) ?usize {
            if (values.len < sorted_keys.len or key_output.len < sorted_keys.len or sum_output.len < sorted_keys.len) return null;
            return runLengthSumSliceAs(U, sorted_keys, values, key_output, sum_output);
        }

        pub inline fn groupBySumSliceAs(
            comptime U: type,
            keys: []const T,
            values: []const T,
            scratch_keys: []T,
            scratch_values: []T,
            key_output: []T,
            sum_output: []U,
        ) usize {
            requireLaneType(U);
            std.debug.assert(values.len >= keys.len);
            std.debug.assert(scratch_keys.len >= keys.len);
            std.debug.assert(scratch_values.len >= keys.len);
            @memcpy(scratch_keys[0..keys.len], keys);
            @memcpy(scratch_values[0..keys.len], values[0..keys.len]);
            var i: usize = 1;
            while (i < keys.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_keys[j] < scratch_keys[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_keys[j], &scratch_keys[j - 1]);
                    std.mem.swap(T, &scratch_values[j], &scratch_values[j - 1]);
                }
            }
            return runLengthSumSliceAs(U, scratch_keys[0..keys.len], scratch_values[0..keys.len], key_output, sum_output);
        }

        pub inline fn groupBySumSliceCheckedAs(
            comptime U: type,
            keys: []const T,
            values: []const T,
            scratch_keys: []T,
            scratch_values: []T,
            key_output: []T,
            sum_output: []U,
        ) ?usize {
            if (values.len < keys.len or scratch_keys.len < keys.len or scratch_values.len < keys.len or key_output.len < keys.len or sum_output.len < keys.len) return null;
            return groupBySumSliceAs(U, keys, values, scratch_keys, scratch_values, key_output, sum_output);
        }

        pub inline fn groupByMapSumSliceAs(
            comptime U: type,
            keys: []const T,
            values: []const T,
            scratch_keys: []T,
            scratch_values: []U,
            key_output: []T,
            sum_output: []U,
            comptime f: fn (T) U,
        ) usize {
            requireLaneType(U);
            std.debug.assert(values.len >= keys.len);
            std.debug.assert(scratch_keys.len >= keys.len);
            std.debug.assert(scratch_values.len >= keys.len);
            @memcpy(scratch_keys[0..keys.len], keys);
            for (values[0..keys.len], scratch_values[0..keys.len]) |value, *mapped| {
                mapped.* = f(value);
            }
            var i: usize = 1;
            while (i < keys.len) : (i += 1) {
                var j = i;
                while (j > 0 and scratch_keys[j] < scratch_keys[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &scratch_keys[j], &scratch_keys[j - 1]);
                    std.mem.swap(U, &scratch_values[j], &scratch_values[j - 1]);
                }
            }

            if (keys.len == 0) return 0;
            var written: usize = 0;
            var current = scratch_keys[0];
            var sum: U = 0;
            i = 0;
            while (i < keys.len) {
                if (i + lanes <= keys.len) {
                    const keys_v = load(scratch_keys[i..]);
                    const changes = keys_v.ne(splat(current));
                    if (changes.firstTrue()) |lane_index| {
                        var j = i;
                        while (j < i + lane_index) : (j += 1) {
                            sum += scratch_values[j];
                        }
                        std.debug.assert(written < key_output.len);
                        std.debug.assert(written < sum_output.len);
                        key_output[written] = current;
                        sum_output[written] = sum;
                        written += 1;
                        i += lane_index;
                        current = scratch_keys[i];
                        sum = 0;
                    } else {
                        sum += Vec(U, lanes).load(scratch_values[i..]).reduceAdd();
                        i += lanes;
                    }
                } else if (scratch_keys[i] == current) {
                    sum += scratch_values[i];
                    i += 1;
                } else {
                    std.debug.assert(written < key_output.len);
                    std.debug.assert(written < sum_output.len);
                    key_output[written] = current;
                    sum_output[written] = sum;
                    written += 1;
                    current = scratch_keys[i];
                    sum = scratch_values[i];
                    i += 1;
                }
            }
            std.debug.assert(written < key_output.len);
            std.debug.assert(written < sum_output.len);
            key_output[written] = current;
            sum_output[written] = sum;
            return written + 1;
        }

        pub inline fn groupByMapSumSliceCheckedAs(
            comptime U: type,
            keys: []const T,
            values: []const T,
            scratch_keys: []T,
            scratch_values: []U,
            key_output: []T,
            sum_output: []U,
            comptime f: fn (T) U,
        ) ?usize {
            if (values.len < keys.len or scratch_keys.len < keys.len or scratch_values.len < keys.len or key_output.len < keys.len or sum_output.len < keys.len) return null;
            return groupByMapSumSliceAs(U, keys, values, scratch_keys, scratch_values, key_output, sum_output, f);
        }

        pub inline fn sortAsc(self: Self) Self {
            var values = self.toArray();
            inline for (1..lanes) |i| {
                var j: usize = i;
                while (j > 0 and values[j] < values[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &values[j], &values[j - 1]);
                }
            }
            return fromArray(values);
        }

        pub inline fn sortDesc(self: Self) Self {
            var values = self.toArray();
            inline for (1..lanes) |i| {
                var j: usize = i;
                while (j > 0 and values[j] > values[j - 1]) : (j -= 1) {
                    std.mem.swap(T, &values[j], &values[j - 1]);
                }
            }
            return fromArray(values);
        }

        pub inline fn load(slice: []const T) Self {
            std.debug.assert(slice.len >= lanes);
            const raw_ptr: *align(1) const Raw = @ptrCast(slice.ptr);
            return .{ .raw = raw_ptr.* };
        }

        pub inline fn loadPtr(ptr: [*]const T) Self {
            return load(ptr[0..lanes]);
        }

        pub inline fn prefetch(slice: []const T, comptime options: std.builtin.PrefetchOptions) void {
            if (slice.len != 0) @prefetch(slice.ptr, options);
        }

        pub inline fn prefetchPtr(ptr: [*]const T, comptime options: std.builtin.PrefetchOptions) void {
            @prefetch(ptr, options);
        }

        pub inline fn loadAligned(slice: []align(@alignOf(Raw)) const T) Self {
            std.debug.assert(slice.len >= lanes);
            const raw_ptr: *align(@alignOf(Raw)) const Raw = @ptrCast(slice.ptr);
            return .{ .raw = raw_ptr.* };
        }

        pub inline fn loadPartial(slice: []const T, fill: T) Self {
            std.debug.assert(slice.len <= lanes);
            var values: [lanes]T = @splat(fill);
            @memcpy(values[0..slice.len], slice);
            return fromArray(values);
        }

        pub inline fn loadN(slice: []const T, count: usize, fill: T) Self {
            std.debug.assert(count <= lanes);
            std.debug.assert(slice.len >= count);
            var values: [lanes]T = @splat(fill);
            @memcpy(values[0..count], slice[0..count]);
            return fromArray(values);
        }

        pub inline fn maskedLoad(slice: []const T, mask: MaskType, fill: T) Self {
            return mask.select(T, load(slice), splat(fill));
        }

        pub inline fn maskedLoadSafe(slice: []const T, mask: MaskType, fill: T) Self {
            const flags = mask.toArray();
            var out: [lanes]T = @splat(fill);
            for (flags, 0..) |flag, lane_index| {
                if (flag) {
                    std.debug.assert(lane_index < slice.len);
                    out[lane_index] = slice[lane_index];
                }
            }
            return fromArray(out);
        }

        pub inline fn store(self: Self, dest: []T) void {
            std.debug.assert(dest.len >= lanes);
            const raw_ptr: *align(1) Raw = @ptrCast(dest.ptr);
            raw_ptr.* = self.raw;
        }

        /// Store with a low-locality write prefetch hint.
        ///
        /// This is a portable streaming-store facade. Today it lowers to
        /// `@prefetch(..., .{ .rw = .write, .locality = 0 })` plus a normal
        /// vector store; target-specific non-temporal stores can later use the
        /// same API.
        pub inline fn storeStreaming(self: Self, dest: []T) void {
            std.debug.assert(dest.len >= lanes);
            @prefetch(dest.ptr, .{ .rw = .write, .locality = 0 });
            self.store(dest);
        }

        pub inline fn storePtr(self: Self, ptr: [*]T) void {
            self.store(ptr[0..lanes]);
        }

        pub inline fn storeAligned(self: Self, dest: []align(@alignOf(Raw)) T) void {
            std.debug.assert(dest.len >= lanes);
            const raw_ptr: *align(@alignOf(Raw)) Raw = @ptrCast(dest.ptr);
            raw_ptr.* = self.raw;
        }

        pub inline fn storeAlignedStreaming(self: Self, dest: []align(@alignOf(Raw)) T) void {
            std.debug.assert(dest.len >= lanes);
            @prefetch(dest.ptr, .{ .rw = .write, .locality = 0 });
            self.storeAligned(dest);
        }

        pub inline fn storePartial(self: Self, dest: []T) void {
            std.debug.assert(dest.len <= lanes);
            const values = self.toArray();
            @memcpy(dest, values[0..dest.len]);
        }

        pub inline fn storeN(self: Self, dest: []T, count: usize) void {
            std.debug.assert(count <= lanes);
            std.debug.assert(dest.len >= count);
            const values = self.toArray();
            @memcpy(dest[0..count], values[0..count]);
        }

        pub inline fn maskedStore(self: Self, dest: []T, mask: MaskType) void {
            const values = self.toArray();
            const flags = mask.toArray();
            for (values, flags, 0..) |value, flag, lane_index| {
                if (flag) {
                    std.debug.assert(lane_index < dest.len);
                    dest[lane_index] = value;
                }
            }
        }

        pub inline fn add(self: Self, rhs: Self) Self {
            return .{ .raw = self.raw + rhs.raw };
        }

        pub inline fn sub(self: Self, rhs: Self) Self {
            return .{ .raw = self.raw - rhs.raw };
        }

        pub inline fn mul(self: Self, rhs: Self) Self {
            return .{ .raw = self.raw * rhs.raw };
        }

        /// Floating-point division or truncating integer division.
        pub inline fn div(self: Self, rhs: Self) Self {
            return switch (@typeInfo(T)) {
                .float => .{ .raw = self.raw / rhs.raw },
                .int => .{ .raw = @divTrunc(self.raw, rhs.raw) },
                else => unreachable,
            };
        }

        pub inline fn addScalar(self: Self, rhs: T) Self {
            return self.add(splat(rhs));
        }

        pub inline fn subScalar(self: Self, rhs: T) Self {
            return self.sub(splat(rhs));
        }

        pub inline fn mulScalar(self: Self, rhs: T) Self {
            return self.mul(splat(rhs));
        }

        pub inline fn divScalar(self: Self, rhs: T) Self {
            return self.div(splat(rhs));
        }

        pub inline fn neg(self: Self) Self {
            comptime requireSignedOrFloat(T, "neg");
            return .{ .raw = -self.raw };
        }

        /// Absolute value. Signed integer minimum values wrap to themselves,
        /// matching common SIMD instruction behavior.
        pub inline fn abs(self: Self) Self {
            return switch (@typeInfo(T)) {
                .float => .{ .raw = @abs(self.raw) },
                .int => |info| if (info.signedness == .unsigned) self else blk: {
                    const z = zero();
                    break :blk MaskType.init(self.raw < z.raw).select(T, Self.init(z.raw -% self.raw), self);
                },
                else => unreachable,
            };
        }

        /// Per-lane absolute difference with an explicit result lane type.
        ///
        /// Floating-point inputs require a floating-point `U`. Integer inputs
        /// require an unsigned `U` at least as wide as `T`, avoiding the
        /// ambiguity of same-width signed abs-diff overflow.
        pub inline fn absDiffAs(self: Self, rhs: Self, comptime U: type) Vec(U, lanes) {
            requireLaneType(U);
            return switch (@typeInfo(T)) {
                .float => blk: {
                    comptime requireFloatLane(U, "absDiffAs");
                    break :blk self.cast(U).sub(rhs.cast(U)).abs();
                },
                .int => |info| blk: {
                    comptime requireAbsDiffIntOutput(T, U, "absDiffAs");
                    if (info.signedness == .unsigned) {
                        const lhs = self.cast(U);
                        const rhs_wide = rhs.cast(U);
                        break :blk lhs.max(rhs_wide).sub(lhs.min(rhs_wide));
                    }

                    const Unsigned = @Int(.unsigned, @bitSizeOf(T));
                    const lhs_minus_rhs = self.subWrap(rhs).bitCast(Unsigned);
                    const rhs_minus_lhs = rhs.subWrap(self).bitCast(Unsigned);
                    break :blk self.ge(rhs).select(Unsigned, lhs_minus_rhs, rhs_minus_lhs).cast(U);
                },
                else => unreachable,
            };
        }

        pub inline fn absDiffWhereAs(self: Self, rhs: Self, mask: MaskType, comptime U: type) Vec(U, lanes) {
            requireLaneType(U);
            return mask.select(U, self.absDiffAs(rhs, U), Vec(U, lanes).splat(0));
        }

        pub inline fn absDiffSumWhereAs(self: Self, rhs: Self, mask: MaskType, comptime U: type) U {
            requireLaneType(U);
            return switch (@typeInfo(T)) {
                .float => blk: {
                    comptime requireFloatLane(U, "absDiffSumWhereAs");
                    break :blk self.absDiffWhereAs(rhs, mask, U).reduceAdd();
                },
                .int => blk: {
                    comptime requireAbsDiffIntOutput(T, U, "absDiffSumWhereAs");
                    const Intermediate = @Int(.unsigned, @bitSizeOf(T));
                    const diff = self.absDiffAs(rhs, Intermediate);
                    break :blk mask.select(Intermediate, diff, Vec(Intermediate, lanes).splat(0)).reduceAddAs(U);
                },
                else => unreachable,
            };
        }

        pub inline fn sqrt(self: Self) Self {
            comptime requireFloatLane(T, "sqrt");
            return .{ .raw = @sqrt(self.raw) };
        }

        pub inline fn reciprocal(self: Self) Self {
            comptime requireFloatLane(T, "reciprocal");
            return one().div(self);
        }

        pub inline fn rsqrt(self: Self) Self {
            comptime requireFloatLane(T, "rsqrt");
            return self.sqrt().reciprocal();
        }

        pub inline fn sin(self: Self) Self {
            comptime requireFloatLane(T, "sin");
            return .{ .raw = @sin(self.raw) };
        }

        pub inline fn cos(self: Self) Self {
            comptime requireFloatLane(T, "cos");
            return .{ .raw = @cos(self.raw) };
        }

        pub inline fn exp(self: Self) Self {
            comptime requireFloatLane(T, "exp");
            return .{ .raw = @exp(self.raw) };
        }

        pub inline fn exp2(self: Self) Self {
            comptime requireFloatLane(T, "exp2");
            return .{ .raw = @exp2(self.raw) };
        }

        pub inline fn log(self: Self) Self {
            comptime requireFloatLane(T, "log");
            return .{ .raw = @log(self.raw) };
        }

        pub inline fn log2(self: Self) Self {
            comptime requireFloatLane(T, "log2");
            return .{ .raw = @log2(self.raw) };
        }

        pub inline fn log10(self: Self) Self {
            comptime requireFloatLane(T, "log10");
            return .{ .raw = @log10(self.raw) };
        }

        pub inline fn floor(self: Self) Self {
            comptime requireFloatLane(T, "floor");
            return .{ .raw = @floor(self.raw) };
        }

        pub inline fn ceil(self: Self) Self {
            comptime requireFloatLane(T, "ceil");
            return .{ .raw = @ceil(self.raw) };
        }

        pub inline fn trunc(self: Self) Self {
            comptime requireFloatLane(T, "trunc");
            return .{ .raw = @trunc(self.raw) };
        }

        pub inline fn round(self: Self) Self {
            comptime requireFloatLane(T, "round");
            return .{ .raw = @round(self.raw) };
        }

        pub inline fn min(self: Self, rhs: Self) Self {
            return .{ .raw = @min(self.raw, rhs.raw) };
        }

        pub inline fn max(self: Self, rhs: Self) Self {
            return .{ .raw = @max(self.raw, rhs.raw) };
        }

        pub inline fn clamp(self: Self, lo: Self, hi: Self) Self {
            return self.max(lo).min(hi);
        }

        /// `self * mul_by + addend`. LLVM is free to fuse this on targets with FMA.
        pub inline fn mulAdd(self: Self, mul_by: Self, addend: Self) Self {
            return switch (@typeInfo(T)) {
                .float => .{ .raw = @mulAdd(Raw, self.raw, mul_by.raw, addend.raw) },
                .int => self.mul(mul_by).add(addend),
                else => unreachable,
            };
        }

        /// `self * mul_by - subtrahend`. LLVM is free to fuse this on targets with FMA.
        pub inline fn mulSub(self: Self, mul_by: Self, subtrahend: Self) Self {
            return switch (@typeInfo(T)) {
                .float => .{ .raw = @mulAdd(Raw, self.raw, mul_by.raw, -subtrahend.raw) },
                .int => self.mul(mul_by).sub(subtrahend),
                else => unreachable,
            };
        }

        /// `-(self * mul_by) + addend`. LLVM is free to fuse this on targets with FMA.
        pub inline fn negMulAdd(self: Self, mul_by: Self, addend: Self) Self {
            comptime requireSignedOrFloat(T, "negMulAdd");
            return switch (@typeInfo(T)) {
                .float => .{ .raw = @mulAdd(Raw, -self.raw, mul_by.raw, addend.raw) },
                .int => self.mul(mul_by).neg().add(addend),
                else => unreachable,
            };
        }

        /// `-(self * mul_by) - subtrahend`. LLVM is free to fuse this on targets with FMA.
        pub inline fn negMulSub(self: Self, mul_by: Self, subtrahend: Self) Self {
            comptime requireSignedOrFloat(T, "negMulSub");
            return switch (@typeInfo(T)) {
                .float => .{ .raw = @mulAdd(Raw, -self.raw, mul_by.raw, -subtrahend.raw) },
                .int => self.mul(mul_by).neg().sub(subtrahend),
                else => unreachable,
            };
        }

        pub inline fn addWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            return blend(mask, self.add(rhs), otherwise);
        }

        pub inline fn subWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            return blend(mask, self.sub(rhs), otherwise);
        }

        pub inline fn mulWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            return blend(mask, self.mul(rhs), otherwise);
        }

        pub inline fn addWrap(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "addWrap");
            return .{ .raw = self.raw +% rhs.raw };
        }

        pub inline fn subWrap(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "subWrap");
            return .{ .raw = self.raw -% rhs.raw };
        }

        pub inline fn addWrapWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            comptime requireIntLane(T, "addWrapWhere");
            return blend(mask, self.addWrap(rhs), otherwise);
        }

        pub inline fn subWrapWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            comptime requireIntLane(T, "subWrapWhere");
            return blend(mask, self.subWrap(rhs), otherwise);
        }

        pub inline fn addSat(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "addSat");
            return .{ .raw = self.raw +| rhs.raw };
        }

        pub inline fn subSat(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "subSat");
            return .{ .raw = self.raw -| rhs.raw };
        }

        pub inline fn addSatWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            comptime requireIntLane(T, "addSatWhere");
            return blend(mask, self.addSat(rhs), otherwise);
        }

        pub inline fn subSatWhere(self: Self, mask: MaskType, rhs: Self, otherwise: Self) Self {
            comptime requireIntLane(T, "subSatWhere");
            return blend(mask, self.subSat(rhs), otherwise);
        }

        pub inline fn bitAnd(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "bitAnd");
            return .{ .raw = self.raw & rhs.raw };
        }

        pub inline fn bitOr(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "bitOr");
            return .{ .raw = self.raw | rhs.raw };
        }

        pub inline fn bitXor(self: Self, rhs: Self) Self {
            comptime requireIntLane(T, "bitXor");
            return .{ .raw = self.raw ^ rhs.raw };
        }

        pub inline fn bitNot(self: Self) Self {
            comptime requireIntLane(T, "bitNot");
            return .{ .raw = ~self.raw };
        }

        pub inline fn bitShiftLeft(self: Self, comptime amount: std.math.Log2Int(T)) Self {
            comptime requireIntLane(T, "bitShiftLeft");
            return .{ .raw = self.raw << @as(@Vector(lanes, std.math.Log2Int(T)), @splat(amount)) };
        }

        pub inline fn bitShiftRight(self: Self, comptime amount: std.math.Log2Int(T)) Self {
            comptime requireIntLane(T, "bitShiftRight");
            return .{ .raw = self.raw >> @as(@Vector(lanes, std.math.Log2Int(T)), @splat(amount)) };
        }

        pub inline fn bitShiftLeftEach(self: Self, amounts: @Vector(lanes, std.math.Log2Int(T))) Self {
            comptime requireIntLane(T, "bitShiftLeftEach");
            return .{ .raw = self.raw << amounts };
        }

        pub inline fn bitShiftRightEach(self: Self, amounts: @Vector(lanes, std.math.Log2Int(T))) Self {
            comptime requireIntLane(T, "bitShiftRightEach");
            return .{ .raw = self.raw >> amounts };
        }

        pub inline fn bitRotateLeft(self: Self, amount: anytype) Self {
            comptime requireIntLane(T, "bitRotateLeft");
            if (comptime @typeInfo(T).int.signedness == .signed) {
                @compileError("bitRotateLeft requires an unsigned integer lane type, got " ++ @typeName(T));
            }
            if (comptime @typeInfo(@TypeOf(amount)) == .vector) {
                return self.bitRotateLeftEach(amount);
            }
            return .{ .raw = std.math.rotl(Raw, self.raw, amount) };
        }

        pub inline fn bitRotateRight(self: Self, amount: anytype) Self {
            comptime requireIntLane(T, "bitRotateRight");
            if (comptime @typeInfo(T).int.signedness == .signed) {
                @compileError("bitRotateRight requires an unsigned integer lane type, got " ++ @typeName(T));
            }
            if (comptime @typeInfo(@TypeOf(amount)) == .vector) {
                return self.bitRotateRightEach(amount);
            }
            return .{ .raw = std.math.rotr(Raw, self.raw, amount) };
        }

        pub inline fn bitRotateLeftEach(self: Self, amounts: @Vector(lanes, std.math.Log2Int(T))) Self {
            comptime requireIntLane(T, "bitRotateLeftEach");
            if (comptime @typeInfo(T).int.signedness == .signed) {
                @compileError("bitRotateLeftEach requires an unsigned integer lane type, got " ++ @typeName(T));
            }
            const values = self.toArray();
            const shifts: [lanes]std.math.Log2Int(T) = amounts;
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| out[i] = std.math.rotl(T, values[i], shifts[i]);
            return fromArray(out);
        }

        pub inline fn bitRotateRightEach(self: Self, amounts: @Vector(lanes, std.math.Log2Int(T))) Self {
            comptime requireIntLane(T, "bitRotateRightEach");
            if (comptime @typeInfo(T).int.signedness == .signed) {
                @compileError("bitRotateRightEach requires an unsigned integer lane type, got " ++ @typeName(T));
            }
            const values = self.toArray();
            const shifts: [lanes]std.math.Log2Int(T) = amounts;
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| out[i] = std.math.rotr(T, values[i], shifts[i]);
            return fromArray(out);
        }

        pub inline fn popCount(self: Self) Vec(std.math.IntFittingRange(0, @bitSizeOf(T)), lanes) {
            comptime requireIntLane(T, "popCount");
            const U = std.math.IntFittingRange(0, @bitSizeOf(T));
            return Vec(U, lanes).init(@popCount(self.raw));
        }

        pub inline fn countLeadingZeros(self: Self) Vec(std.math.IntFittingRange(0, @bitSizeOf(T)), lanes) {
            comptime requireIntLane(T, "countLeadingZeros");
            const U = std.math.IntFittingRange(0, @bitSizeOf(T));
            return Vec(U, lanes).init(@clz(self.raw));
        }

        pub inline fn countTrailingZeros(self: Self) Vec(std.math.IntFittingRange(0, @bitSizeOf(T)), lanes) {
            comptime requireIntLane(T, "countTrailingZeros");
            const U = std.math.IntFittingRange(0, @bitSizeOf(T));
            return Vec(U, lanes).init(@ctz(self.raw));
        }

        pub inline fn eq(self: Self, rhs: Self) MaskType {
            return MaskType.init(self.raw == rhs.raw);
        }

        pub inline fn ne(self: Self, rhs: Self) MaskType {
            return MaskType.init(self.raw != rhs.raw);
        }

        pub inline fn lt(self: Self, rhs: Self) MaskType {
            return MaskType.init(self.raw < rhs.raw);
        }

        pub inline fn le(self: Self, rhs: Self) MaskType {
            return MaskType.init(self.raw <= rhs.raw);
        }

        pub inline fn gt(self: Self, rhs: Self) MaskType {
            return MaskType.init(self.raw > rhs.raw);
        }

        pub inline fn ge(self: Self, rhs: Self) MaskType {
            return MaskType.init(self.raw >= rhs.raw);
        }

        pub inline fn blend(mask: MaskType, if_true: Self, if_false: Self) Self {
            return mask.select(T, if_true, if_false);
        }

        pub inline fn reduceAdd(self: Self) T {
            return @reduce(.Add, self.raw);
        }

        pub inline fn reduceAddAs(self: Self, comptime U: type) U {
            requireLaneType(U);
            return self.cast(U).reduceAdd();
        }

        pub inline fn reduceAddWhere(self: Self, mask: MaskType) T {
            return blend(mask, self, zero()).reduceAdd();
        }

        pub inline fn reduceAddWhereAs(self: Self, mask: MaskType, comptime U: type) U {
            requireLaneType(U);
            return mask.select(U, self.cast(U), Vec(U, lanes).splat(0)).reduceAdd();
        }

        pub inline fn reduceMul(self: Self) T {
            return @reduce(.Mul, self.raw);
        }

        pub inline fn reduceMin(self: Self) T {
            return @reduce(.Min, self.raw);
        }

        /// Reduce the selected lanes by minimum. `empty_fill` is used for
        /// inactive lanes and is returned when `mask` has no true lanes.
        pub inline fn reduceMinWhere(self: Self, mask: MaskType, empty_fill: T) T {
            return blend(mask, self, splat(empty_fill)).reduceMin();
        }

        pub inline fn reduceMax(self: Self) T {
            return @reduce(.Max, self.raw);
        }

        /// Reduce the selected lanes by maximum. `empty_fill` is used for
        /// inactive lanes and is returned when `mask` has no true lanes.
        pub inline fn reduceMaxWhere(self: Self, mask: MaskType, empty_fill: T) T {
            return blend(mask, self, splat(empty_fill)).reduceMax();
        }

        pub inline fn indexOfMin(self: Self) Index {
            return self.eq(splat(self.reduceMin())).firstTrue().?;
        }

        pub inline fn indexOfMax(self: Self) Index {
            return self.eq(splat(self.reduceMax())).firstTrue().?;
        }

        pub inline fn reduceAnd(self: Self) T {
            comptime requireIntLane(T, "reduceAnd");
            return @reduce(.And, self.raw);
        }

        pub inline fn reduceOr(self: Self) T {
            comptime requireIntLane(T, "reduceOr");
            return @reduce(.Or, self.raw);
        }

        pub inline fn reduceXor(self: Self) T {
            comptime requireIntLane(T, "reduceXor");
            return @reduce(.Xor, self.raw);
        }

        pub inline fn dot(self: Self, rhs: Self) T {
            return self.mul(rhs).reduceAdd();
        }

        pub inline fn dotAs(self: Self, rhs: Self, comptime U: type) U {
            requireLaneType(U);
            return self.cast(U).mul(rhs.cast(U)).reduceAdd();
        }

        pub inline fn dotWhere(self: Self, rhs: Self, mask: MaskType) T {
            return self.mul(rhs).reduceAddWhere(mask);
        }

        pub inline fn dotWhereAs(self: Self, rhs: Self, mask: MaskType, comptime U: type) U {
            requireLaneType(U);
            const product = self.cast(U).mul(rhs.cast(U));
            return mask.select(U, product, Vec(U, lanes).splat(0)).reduceAdd();
        }

        pub inline fn squaredNormAs(self: Self, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "squaredNormAs");
            comptime requireFloatLane(U, "squaredNormAs");
            const values = self.cast(U);
            return values.mul(values).reduceAdd();
        }

        pub inline fn squaredNormWhereAs(self: Self, mask: MaskType, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "squaredNormWhereAs");
            comptime requireFloatLane(U, "squaredNormWhereAs");
            const values = self.cast(U);
            const squared = values.mul(values);
            return mask.select(U, squared, Vec(U, lanes).splat(0)).reduceAdd();
        }

        pub inline fn squaredDistanceAs(self: Self, rhs: Self, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "squaredDistanceAs");
            comptime requireFloatLane(U, "squaredDistanceAs");
            const diff = self.cast(U).sub(rhs.cast(U));
            return diff.mul(diff).reduceAdd();
        }

        pub inline fn squaredDistanceWhereAs(self: Self, rhs: Self, mask: MaskType, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "squaredDistanceWhereAs");
            comptime requireFloatLane(U, "squaredDistanceWhereAs");
            const diff = self.cast(U).sub(rhs.cast(U));
            const squared = diff.mul(diff);
            return mask.select(U, squared, Vec(U, lanes).splat(0)).reduceAdd();
        }

        pub inline fn manhattanDistanceAs(self: Self, rhs: Self, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "manhattanDistanceAs");
            comptime requireFloatLane(U, "manhattanDistanceAs");
            return self.cast(U).sub(rhs.cast(U)).abs().reduceAdd();
        }

        pub inline fn manhattanDistanceWhereAs(self: Self, rhs: Self, mask: MaskType, comptime U: type) U {
            @setEvalBranchQuota(10_000);
            comptime requireFloatLane(T, "manhattanDistanceWhereAs");
            comptime requireFloatLane(U, "manhattanDistanceWhereAs");
            const distance = self.cast(U).sub(rhs.cast(U)).abs();
            return mask.select(U, distance, Vec(U, lanes).splat(0)).reduceAdd();
        }

        pub inline fn prefixAdd(self: Self) Self {
            return .{ .raw = simd.prefixScan(.Add, 1, self.raw) };
        }

        pub inline fn prefixMin(self: Self) Self {
            return .{ .raw = simd.prefixScan(.Min, 1, self.raw) };
        }

        pub inline fn prefixMax(self: Self) Self {
            return .{ .raw = simd.prefixScan(.Max, 1, self.raw) };
        }

        pub inline fn prefixAnd(self: Self) Self {
            comptime requireIntLane(T, "prefixAnd");
            return .{ .raw = simd.prefixScan(.And, 1, self.raw) };
        }

        pub inline fn prefixOr(self: Self) Self {
            comptime requireIntLane(T, "prefixOr");
            return .{ .raw = simd.prefixScan(.Or, 1, self.raw) };
        }

        pub inline fn prefixXor(self: Self) Self {
            comptime requireIntLane(T, "prefixXor");
            return .{ .raw = simd.prefixScan(.Xor, 1, self.raw) };
        }

        pub inline fn reverse(self: Self) Self {
            return .{ .raw = simd.reverseOrder(self.raw) };
        }

        pub inline fn shiftLeft(self: Self, comptime amount: Count, fill: T) Self {
            return .{ .raw = simd.shiftElementsLeft(self.raw, amount, fill) };
        }

        pub inline fn shiftRight(self: Self, comptime amount: Count, fill: T) Self {
            return .{ .raw = simd.shiftElementsRight(self.raw, amount, fill) };
        }

        pub inline fn rotateLeft(self: Self, comptime amount: Count) Self {
            return .{ .raw = simd.rotateElementsLeft(self.raw, amount) };
        }

        pub inline fn rotateRight(self: Self, comptime amount: Count) Self {
            return .{ .raw = simd.rotateElementsRight(self.raw, amount) };
        }

        pub inline fn swizzle(self: Self, comptime indexes: [lanes]i32) Self {
            return .{ .raw = @shuffle(T, self.raw, undefined, indexes) };
        }

        pub inline fn tableLookup(self: Self, indexes: IndexVector, fill: T) Self {
            const values = self.toArray();
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                out[i] = if (idx[i] < lanes) values[idx[i]] else fill;
            }
            return fromArray(out);
        }

        pub inline fn tableLookup2(a: Self, b: Self, indexes: IndexVector, fill: T) Self {
            const av = a.toArray();
            const bv = b.toArray();
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                out[i] = if (idx[i] < lanes)
                    av[idx[i]]
                else if (idx[i] < lanes * 2)
                    bv[idx[i] - lanes]
                else
                    fill;
            }
            return fromArray(out);
        }

        pub inline fn tableLookup4(a: Self, b: Self, c: Self, d: Self, indexes: IndexVector, fill: T) Self {
            const av = a.toArray();
            const bv = b.toArray();
            const cv = c.toArray();
            const dv = d.toArray();
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                out[i] = if (idx[i] < lanes)
                    av[idx[i]]
                else if (idx[i] < lanes * 2)
                    bv[idx[i] - lanes]
                else if (idx[i] < lanes * 3)
                    cv[idx[i] - lanes * 2]
                else if (idx[i] < lanes * 4)
                    dv[idx[i] - lanes * 3]
                else
                    fill;
            }
            return fromArray(out);
        }

        pub inline fn tableLookupFrom(comptime table_len: usize, table: *const [table_len]T, indexes: IndexVector, fill: T) Self {
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                out[i] = if (idx[i] < table_len) table[idx[i]] else fill;
            }
            return fromArray(out);
        }

        pub inline fn tableLookupBytes(comptime table_len: usize, table: *const [table_len]u8, indexes: IndexVector, fill: u8) Self {
            if (T != u8) @compileError("tableLookupBytes is only available on u8 vectors");
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                out[i] = if (idx[i] < table_len) table[idx[i]] else fill;
            }
            return fromArray(out);
        }

        pub inline fn extract(self: Self, comptime first: usize, comptime count: usize) Vec(T, count) {
            return Vec(T, count).init(simd.extract(self.raw, first, count));
        }

        pub inline fn lowerHalf(self: Self) Vec(T, lanes / 2) {
            if (lanes % 2 != 0) @compileError("lowerHalf requires an even lane count");
            return self.extract(0, lanes / 2);
        }

        pub inline fn upperHalf(self: Self) Vec(T, lanes / 2) {
            if (lanes % 2 != 0) @compileError("upperHalf requires an even lane count");
            return self.extract(lanes / 2, lanes / 2);
        }

        pub inline fn promoteLower(self: Self, comptime U: type) Vec(U, lanes / 2) {
            if (lanes % 2 != 0) @compileError("promoteLower requires an even lane count");
            return self.lowerHalf().widen(U);
        }

        pub inline fn promoteUpper(self: Self, comptime U: type) Vec(U, lanes / 2) {
            if (lanes % 2 != 0) @compileError("promoteUpper requires an even lane count");
            return self.upperHalf().widen(U);
        }

        pub inline fn join(self: Self, rhs: Self) Vec(T, lanes * 2) {
            return Vec(T, lanes * 2).init(simd.join(self.raw, rhs.raw));
        }

        /// a0,b0,a1,b1,... from the lower half of `a` and `b`.
        pub inline fn interleaveLower(a: Self, b: Self) Self {
            if (lanes % 2 != 0) @compileError("interleaveLower requires an even lane count");
            return .{ .raw = @shuffle(T, a.raw, b.raw, interleaveMask(lanes, 0)) };
        }

        /// aN,bN,aN+1,bN+1,... from the upper half of `a` and `b`.
        pub inline fn interleaveUpper(a: Self, b: Self) Self {
            if (lanes % 2 != 0) @compileError("interleaveUpper requires an even lane count");
            return .{ .raw = @shuffle(T, a.raw, b.raw, interleaveMask(lanes, lanes / 2)) };
        }

        pub inline fn unzipEven(self: Self) Vec(T, lanes / 2) {
            if (lanes % 2 != 0) @compileError("unzipEven requires an even lane count");
            const values = self.toArray();
            var out: [lanes / 2]T = undefined;
            inline for (0..lanes / 2) |i| out[i] = values[i * 2];
            return Vec(T, lanes / 2).fromArray(out);
        }

        pub inline fn unzipOdd(self: Self) Vec(T, lanes / 2) {
            if (lanes % 2 != 0) @compileError("unzipOdd requires an even lane count");
            const values = self.toArray();
            var out: [lanes / 2]T = undefined;
            inline for (0..lanes / 2) |i| out[i] = values[i * 2 + 1];
            return Vec(T, lanes / 2).fromArray(out);
        }

        pub inline fn unzip(self: Self) struct {
            even: Vec(T, lanes / 2),
            odd: Vec(T, lanes / 2),
        } {
            return .{
                .even = self.unzipEven(),
                .odd = self.unzipOdd(),
            };
        }

        pub inline fn cast(self: Self, comptime U: type) Vec(U, lanes) {
            requireLaneType(U);
            const values = self.toArray();
            var out: [lanes]U = undefined;
            inline for (0..lanes) |i| {
                out[i] = castScalar(U, values[i]);
            }
            return Vec(U, lanes).fromArray(out);
        }

        pub inline fn widen(self: Self, comptime U: type) Vec(U, lanes) {
            requireLaneType(U);
            if (@bitSizeOf(U) <= @bitSizeOf(T)) {
                @compileError("widen requires a destination lane type larger than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            return self.cast(U);
        }

        pub inline fn narrow(self: Self, comptime U: type) Vec(U, lanes) {
            requireLaneType(U);
            if (@bitSizeOf(U) >= @bitSizeOf(T)) {
                @compileError("narrow requires a destination lane type smaller than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            return self.cast(U);
        }

        pub inline fn narrowSat(self: Self, comptime U: type) Vec(U, lanes) {
            @setEvalBranchQuota(10_000);
            comptime requireIntLane(T, "narrowSat");
            comptime requireIntLane(U, "narrowSat");
            if (@bitSizeOf(U) >= @bitSizeOf(T)) {
                @compileError("narrowSat requires a destination lane type smaller than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            const values = self.toArray();
            var out: [lanes]U = undefined;
            inline for (0..lanes) |i| {
                out[i] = saturatingIntCastScalar(U, values[i]);
            }
            return Vec(U, lanes).fromArray(out);
        }

        pub inline fn narrowWrap(self: Self, comptime U: type) Vec(U, lanes) {
            comptime requireIntLane(T, "narrowWrap");
            comptime requireIntLane(U, "narrowWrap");
            if (@bitSizeOf(U) >= @bitSizeOf(T)) {
                @compileError("narrowWrap requires a destination lane type smaller than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            const values = self.toArray();
            var out: [lanes]U = undefined;
            inline for (0..lanes) |i| {
                out[i] = wrappingIntCastScalar(U, values[i]);
            }
            return Vec(U, lanes).fromArray(out);
        }

        pub inline fn narrowPair(comptime U: type, lo: Vec(U, lanes / 2), hi: Vec(U, lanes / 2)) Self {
            if (lanes % 2 != 0) @compileError("narrowPair requires an even lane count");
            requireLaneType(U);
            if (@bitSizeOf(U) <= @bitSizeOf(T)) {
                @compileError("narrowPair requires source lane type larger than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            return lo.narrow(T).join(hi.narrow(T));
        }

        pub inline fn narrowPairWrap(comptime U: type, lo: Vec(U, lanes / 2), hi: Vec(U, lanes / 2)) Self {
            if (lanes % 2 != 0) @compileError("narrowPairWrap requires an even lane count");
            comptime requireIntLane(T, "narrowPairWrap");
            comptime requireIntLane(U, "narrowPairWrap");
            if (@bitSizeOf(U) <= @bitSizeOf(T)) {
                @compileError("narrowPairWrap requires source lane type larger than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            return lo.narrowWrap(T).join(hi.narrowWrap(T));
        }

        pub inline fn narrowPairSat(comptime U: type, lo: Vec(U, lanes / 2), hi: Vec(U, lanes / 2)) Self {
            if (lanes % 2 != 0) @compileError("narrowPairSat requires an even lane count");
            comptime requireIntLane(T, "narrowPairSat");
            comptime requireIntLane(U, "narrowPairSat");
            if (@bitSizeOf(U) <= @bitSizeOf(T)) {
                @compileError("narrowPairSat requires source lane type larger than " ++ @typeName(T) ++ ", got " ++ @typeName(U));
            }
            return lo.narrowSat(T).join(hi.narrowSat(T));
        }

        pub inline fn bitCast(self: Self, comptime U: type) Vec(U, lanes) {
            requireLaneType(U);
            if (@bitSizeOf(U) != @bitSizeOf(T)) {
                @compileError("bitCast requires equal lane bit sizes, got " ++ @typeName(T) ++ " and " ++ @typeName(U));
            }
            return Vec(U, lanes).init(@bitCast(self.raw));
        }

        pub inline fn gather(base: []const T, indexes: IndexVector) Self {
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            for (idx, 0..) |source_index, lane_index| {
                std.debug.assert(source_index < base.len);
                out[lane_index] = base[source_index];
            }
            return fromArray(out);
        }

        pub inline fn maskedGather(base: []const T, indexes: IndexVector, mask: MaskType, fill: T) Self {
            const idx = @as([lanes]usize, indexes);
            const flags = mask.toArray();
            var out: [lanes]T = @splat(fill);
            for (idx, flags, 0..) |source_index, flag, lane_index| {
                if (flag) {
                    std.debug.assert(source_index < base.len);
                    out[lane_index] = base[source_index];
                }
            }
            return fromArray(out);
        }

        pub inline fn gatherScaled(base: []const T, indexes: IndexVector, scale: usize) Self {
            const idx = @as([lanes]usize, indexes);
            var out: [lanes]T = undefined;
            for (idx, 0..) |source_index, lane_index| {
                const scaled_index = source_index * scale;
                std.debug.assert(scaled_index < base.len);
                out[lane_index] = base[scaled_index];
            }
            return fromArray(out);
        }

        pub inline fn maskedGatherScaled(base: []const T, indexes: IndexVector, scale: usize, mask: MaskType, fill: T) Self {
            const idx = @as([lanes]usize, indexes);
            const flags = mask.toArray();
            var out: [lanes]T = @splat(fill);
            for (idx, flags, 0..) |source_index, flag, lane_index| {
                if (flag) {
                    const scaled_index = source_index * scale;
                    std.debug.assert(scaled_index < base.len);
                    out[lane_index] = base[scaled_index];
                }
            }
            return fromArray(out);
        }

        pub inline fn scatter(self: Self, dest: []T, indexes: IndexVector) void {
            const idx = @as([lanes]usize, indexes);
            const values = self.toArray();
            for (idx, values) |dest_index, value| {
                std.debug.assert(dest_index < dest.len);
                dest[dest_index] = value;
            }
        }

        pub inline fn scatterScaled(self: Self, dest: []T, indexes: IndexVector, scale: usize) void {
            const idx = @as([lanes]usize, indexes);
            const values = self.toArray();
            for (idx, values) |dest_index, value| {
                const scaled_index = dest_index * scale;
                std.debug.assert(scaled_index < dest.len);
                dest[scaled_index] = value;
            }
        }

        pub inline fn maskedScatter(self: Self, dest: []T, indexes: IndexVector, mask: MaskType) void {
            const idx = @as([lanes]usize, indexes);
            const values = self.toArray();
            const flags = mask.toArray();
            for (idx, values, flags) |dest_index, value, flag| {
                if (flag) {
                    std.debug.assert(dest_index < dest.len);
                    dest[dest_index] = value;
                }
            }
        }

        pub inline fn maskedScatterScaled(self: Self, dest: []T, indexes: IndexVector, scale: usize, mask: MaskType) void {
            const idx = @as([lanes]usize, indexes);
            const values = self.toArray();
            const flags = mask.toArray();
            for (idx, values, flags) |dest_index, value, flag| {
                if (flag) {
                    const scaled_index = dest_index * scale;
                    std.debug.assert(scaled_index < dest.len);
                    dest[scaled_index] = value;
                }
            }
        }

        pub const CompressResult = struct {
            vector: Self,
            count: usize,
        };

        /// Stable lane compaction. Selected lanes are packed at the beginning;
        /// remaining lanes are filled with `fill`.
        pub inline fn compress(self: Self, mask: MaskType, fill: T) CompressResult {
            const values = self.toArray();
            const flags = mask.toArray();
            var out: [lanes]T = @splat(fill);
            var n: usize = 0;
            for (values, flags) |value, flag| {
                if (flag) {
                    out[n] = value;
                    n += 1;
                }
            }
            return .{ .vector = fromArray(out), .count = n };
        }

        pub inline fn filter(self: Self, comptime predicate: fn (T) bool, fill: T) CompressResult {
            return self.compress(self.maskFrom(predicate), fill);
        }

        /// Inverse of `compress`: source lanes are consumed densely and placed
        /// in lanes selected by `mask`; unselected lanes are filled with `fill`.
        pub inline fn expand(self: Self, mask: MaskType, fill: T) Self {
            const values = self.toArray();
            const flags = mask.toArray();
            var out: [lanes]T = @splat(fill);
            var n: usize = 0;
            for (flags, 0..) |flag, lane_index| {
                if (flag) {
                    std.debug.assert(n < lanes);
                    out[lane_index] = values[n];
                    n += 1;
                }
            }
            return fromArray(out);
        }

        /// Dense load followed by `expand`: source elements are consumed in
        /// order and placed into lanes selected by `mask`; unselected lanes are
        /// filled with `fill`.
        pub inline fn expandLoad(src: []const T, mask: MaskType, fill: T) Self {
            const flags = mask.toArray();
            var out: [lanes]T = @splat(fill);
            var n: usize = 0;
            for (flags, 0..) |flag, lane_index| {
                if (flag) {
                    std.debug.assert(n < src.len);
                    out[lane_index] = src[n];
                    n += 1;
                }
            }
            return fromArray(out);
        }

        /// Stable compressed store. Returns the number of written lanes.
        pub inline fn compressStore(self: Self, mask: MaskType, dest: []T) usize {
            const values = self.toArray();
            const flags = mask.toArray();
            var n: usize = 0;
            for (values, flags) |value, flag| {
                if (flag) {
                    std.debug.assert(n < dest.len);
                    dest[n] = value;
                    n += 1;
                }
            }
            return n;
        }
    };
}

/// SIMD complex vector represented as separate real and imaginary vectors.
///
/// This keeps the API explicit and Zig-friendly: storage can be interleaved
/// (`re0, im0, re1, im1, ...`) at the boundary, while computation remains a
/// pair of normal `Vec` values that LLVM can optimize independently.
pub inline fn ComplexVec(comptime T: type, comptime lanes: usize) type {
    requireFloatLane(T, "ComplexVec");
    requireLanes(lanes);

    const V = Vec(T, lanes);

    return struct {
        const Self = @This();

        pub const Lane = T;
        pub const lane_count = lanes;
        pub const Part = V;

        re: V,
        im: V,

        pub inline fn init(re: V, im: V) Self {
            return .{ .re = re, .im = im };
        }

        pub inline fn zero() Self {
            return splat(0, 0);
        }

        pub inline fn splat(re: T, im: T) Self {
            return .{ .re = V.splat(re), .im = V.splat(im) };
        }

        pub inline fn fromArrays(re: [lanes]T, im: [lanes]T) Self {
            return .{ .re = V.fromArray(re), .im = V.fromArray(im) };
        }

        pub inline fn loadInterleaved(slice: []const T) Self {
            std.debug.assert(slice.len >= lanes * 2);
            var re: [lanes]T = undefined;
            var im: [lanes]T = undefined;
            inline for (0..lanes) |i| {
                re[i] = slice[i * 2];
                im[i] = slice[i * 2 + 1];
            }
            return fromArrays(re, im);
        }

        pub inline fn storeInterleaved(self: Self, dest: []T) void {
            std.debug.assert(dest.len >= lanes * 2);
            const re = self.re.toArray();
            const im = self.im.toArray();
            inline for (0..lanes) |i| {
                dest[i * 2] = re[i];
                dest[i * 2 + 1] = im[i];
            }
        }

        pub inline fn add(self: Self, rhs: Self) Self {
            return .{ .re = self.re.add(rhs.re), .im = self.im.add(rhs.im) };
        }

        pub inline fn sub(self: Self, rhs: Self) Self {
            return .{ .re = self.re.sub(rhs.re), .im = self.im.sub(rhs.im) };
        }

        pub inline fn neg(self: Self) Self {
            return .{ .re = self.re.neg(), .im = self.im.neg() };
        }

        pub inline fn conj(self: Self) Self {
            return .{ .re = self.re, .im = self.im.neg() };
        }

        pub inline fn scale(self: Self, factor: V) Self {
            return .{ .re = self.re.mul(factor), .im = self.im.mul(factor) };
        }

        pub inline fn mul(self: Self, rhs: Self) Self {
            return .{
                .re = self.re.mulSub(rhs.re, self.im.mul(rhs.im)),
                .im = self.re.mulAdd(rhs.im, self.im.mul(rhs.re)),
            };
        }

        pub inline fn mulAdd(self: Self, rhs: Self, addend: Self) Self {
            return self.mul(rhs).add(addend);
        }

        pub inline fn abs2(self: Self) V {
            return self.re.mulAdd(self.re, self.im.mul(self.im));
        }
    };
}

/// CPU string useful for diagnostics and examples.
pub fn targetSummary() []const u8 {
    return @tagName(builtin.cpu.arch) ++ "-" ++ @tagName(builtin.os.tag);
}

fn dispatchScalar(_: []const u32) u64 {
    return 1;
}

fn dispatchNative(_: []const u32) u64 {
    return 2;
}

fn dispatchWide(_: []const u32) u64 {
    return 3;
}

fn squareI32(value: i32) i32 {
    return value * value;
}

fn squareI32ToI64(value: i32) i64 {
    return @as(i64, value) * @as(i64, value);
}

fn isPositiveI32(value: i32) u32 {
    return @intFromBool(value > 0);
}

fn isPositiveBoolI32(value: i32) bool {
    return value > 0;
}

fn greaterThan20I32(value: i32) bool {
    return value > 20;
}

fn greaterThan100I32(value: i32) bool {
    return value > 100;
}

fn maxI32(a: i32, b: i32) i32 {
    return @max(a, b);
}

fn lessThanI32(a: i32, b: i32) u32 {
    return @intFromBool(a < b);
}

fn lhsPositiveAndRhsPositiveI32(a: i32, b: i32) bool {
    return a > 0 and b > 0;
}

fn firstPositiveF32(a: f32, _: f32) bool {
    return a > 0;
}

fn positiveF32(value: f32) bool {
    return value > 0;
}

fn nonNegativeF32(value: f32) bool {
    return value >= 0;
}

fn lessThan100U8(value: u8) bool {
    return value < 100;
}

fn addI32(a: i32, b: i32) i32 {
    return a + b;
}

fn addToI32(acc: i32, value: i32) i32 {
    return acc + value;
}

test "runtime dispatch table selection" {
    const Fn = *const fn ([]const u32) u64;
    const Table = DispatchTable(Fn);
    const table: Table = .{
        .scalar = dispatchScalar,
        .native = dispatchNative,
        .wide = dispatchWide,
    };

    const scalar_features: DispatchFeatures = .{ .native_lanes = 1, .max_lanes = 1 };
    try std.testing.expectEqual(@as(u64, 1), table.select(.scalar, scalar_features)(&.{}));
    try std.testing.expectEqual(@as(u64, 2), table.select(.native, scalar_features)(&.{}));
    try std.testing.expectEqual(@as(u64, 3), table.select(.wide, scalar_features)(&.{}));
    try std.testing.expectEqual(@as(u64, 2), table.select(.auto, scalar_features)(&.{}));

    const wide_features: DispatchFeatures = .{ .native_lanes = 4, .max_lanes = 8, .prefer_wide = true };
    try std.testing.expectEqual(@as(u64, 3), table.select(.auto, wide_features)(&.{}));

    const fallback: Table = .{ .scalar = dispatchScalar };
    try std.testing.expectEqual(@as(u64, 1), fallback.select(.wide, wide_features)(&.{}));

    const defaults = defaultDispatchFeatures(u32);
    try std.testing.expect(defaults.native_lanes >= 1);
    try std.testing.expect(defaults.max_lanes >= defaults.native_lanes);
}

test "runtime dispatch registry selection" {
    const Fn = *const fn ([]const u32) u64;
    const Registry = DispatchRegistry(Fn);
    const registry: Registry = .{
        .scalar = .{ .name = "scalar", .function = dispatchScalar },
        .native = .{ .name = "native", .function = dispatchNative },
        .wide = .{ .name = "wide", .function = dispatchWide },
    };

    const scalar_features: DispatchFeatures = .{ .native_lanes = 1, .max_lanes = 1 };
    try std.testing.expectEqualStrings("native", registry.selectEntry(.auto, scalar_features).name);
    try std.testing.expectEqual(@as(u64, 2), registry.select(.auto, scalar_features)(&.{}));

    const wide_features: DispatchFeatures = .{ .native_lanes = 4, .max_lanes = 8, .prefer_wide = true };
    try std.testing.expectEqualStrings("wide", registry.selectEntry(.auto, wide_features).name);
    try std.testing.expectEqual(@as(u64, 3), registry.select(.auto, wide_features)(&.{}));

    const fallback: Registry = .{ .scalar = .{ .name = "scalar", .function = dispatchScalar } };
    try std.testing.expectEqualStrings("scalar", fallback.selectEntry(.wide, wide_features).name);
    try std.testing.expectEqual(@as(u64, 1), fallback.table().select(.wide, wide_features)(&.{}));
}

test "dispatched algorithm call" {
    const Fn = *const fn ([]const u32) u64;
    const Registry = DispatchRegistry(Fn);
    const Algorithm = DispatchedAlgorithm(Fn);
    const registry: Registry = .{
        .scalar = .{ .name = "scalar", .function = dispatchScalar },
        .native = .{ .name = "native", .function = dispatchNative },
        .wide = .{ .name = "wide", .function = dispatchWide },
    };

    const algorithm: Algorithm = .{
        .registry = registry,
        .features = .{ .native_lanes = 4, .max_lanes = 8, .prefer_wide = true },
    };
    try std.testing.expectEqualStrings("wide", algorithm.selected().name);
    try std.testing.expectEqual(@as(u64, 3), algorithm.call(.{&.{ 1, 2, 3 }}));
}

test "target and runtime feature snapshots" {
    const features = currentTargetFeatures();
    try std.testing.expectEqual(
        features.sse2 or features.sse4_1 or features.sse4_2 or features.avx or features.avx2 or features.avx512f or features.avx512bw or features.avx512dq or features.avx512vl or features.avx512vpopcntdq or
            features.neon or features.sve or features.sve2 or features.wasm_simd128 or features.riscv_v,
        features.anySimd(),
    );

    const parsed = TargetFeatures.parse("sse2,sse4.2 avx2;fma popcnt avx512f avx512bw avx512dq avx512vl avx512vpopcntdq simd128;sve2;rvv;zvl256b");
    try std.testing.expect(parsed.sse2);
    try std.testing.expect(parsed.sse4_2);
    try std.testing.expect(parsed.avx2);
    try std.testing.expect(parsed.fma);
    try std.testing.expect(parsed.popcnt);
    try std.testing.expect(parsed.avx512f);
    try std.testing.expect(parsed.avx512bw);
    try std.testing.expect(parsed.avx512dq);
    try std.testing.expect(parsed.avx512vl);
    try std.testing.expect(parsed.avx512vpopcntdq);
    try std.testing.expect(parsed.wasm_simd128);
    try std.testing.expect(parsed.sve2);
    try std.testing.expect(parsed.riscv_v);
    try std.testing.expect(parsed.riscv_zvl256b);
    try std.testing.expect(parsed.preferWide());
    const parsed_strategy = platformStrategyFromFeatures(parsed);
    try std.testing.expectEqual(PlatformClass.x86_avx512, parsed_strategy.class);
    try std.testing.expectEqual(@as(usize, 512), parsed_strategy.recommended_vector_bits);
    try std.testing.expect(parsed_strategy.prefer_fma);
    try std.testing.expect(parsed_strategy.prefer_popcount);
    try std.testing.expect(parsed_strategy.prefer_gather_scatter);
    try std.testing.expect(parsed_strategy.prefer_predication);

    var avx2_cpu = std.Target.Cpu.Model.generic(.x86_64).toCpu(.x86_64);
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.sse2));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.sse4_1));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.sse4_2));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx2));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.fma));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.popcnt));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx512f));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx512bw));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx512dq));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx512vl));
    avx2_cpu.features.addFeature(@intFromEnum(std.Target.x86.Feature.avx512vpopcntdq));
    const from_cpu = targetFeaturesFromCpu(avx2_cpu);
    try std.testing.expect(from_cpu.sse2);
    try std.testing.expect(from_cpu.sse4_1);
    try std.testing.expect(from_cpu.sse4_2);
    try std.testing.expect(from_cpu.avx);
    try std.testing.expect(from_cpu.avx2);
    try std.testing.expect(from_cpu.fma);
    try std.testing.expect(from_cpu.popcnt);
    try std.testing.expect(from_cpu.avx512f);
    try std.testing.expect(from_cpu.avx512bw);
    try std.testing.expect(from_cpu.avx512dq);
    try std.testing.expect(from_cpu.avx512vl);
    try std.testing.expect(from_cpu.avx512vpopcntdq);
    try std.testing.expect(from_cpu.preferWide());

    const avx2_strategy = platformStrategyFromFeatures(TargetFeatures.parse("sse2,avx2,fma,popcnt"));
    try std.testing.expectEqual(PlatformClass.x86_avx, avx2_strategy.class);
    try std.testing.expectEqual(@as(usize, 256), avx2_strategy.recommended_vector_bits);
    try std.testing.expect(avx2_strategy.prefer_fma);
    try std.testing.expect(avx2_strategy.prefer_popcount);
    try std.testing.expect(avx2_strategy.prefer_gather_scatter);

    const sse_strategy = platformStrategyFromFeatures(TargetFeatures.parse("sse2,sse4.2,popcnt"));
    try std.testing.expectEqual(PlatformClass.x86_sse, sse_strategy.class);
    try std.testing.expectEqual(@as(usize, 128), sse_strategy.recommended_vector_bits);
    try std.testing.expect(sse_strategy.prefer_popcount);
    try std.testing.expect(!sse_strategy.prefer_gather_scatter);

    var sve_cpu = std.Target.Cpu.Model.generic(.aarch64).toCpu(.aarch64);
    sve_cpu.features.addFeature(@intFromEnum(std.Target.aarch64.Feature.neon));
    sve_cpu.features.addFeature(@intFromEnum(std.Target.aarch64.Feature.sve));
    sve_cpu.features.addFeature(@intFromEnum(std.Target.aarch64.Feature.sve2));
    const from_sve_cpu = targetFeaturesFromCpu(sve_cpu);
    try std.testing.expect(from_sve_cpu.neon);
    try std.testing.expect(from_sve_cpu.sve);
    try std.testing.expect(from_sve_cpu.sve2);
    try std.testing.expect(from_sve_cpu.preferWide());
    const sve_strategy = platformStrategyFromFeatures(from_sve_cpu);
    try std.testing.expectEqual(PlatformClass.arm_sve, sve_strategy.class);
    try std.testing.expectEqual(@as(usize, 512), sve_strategy.recommended_vector_bits);
    try std.testing.expect(sve_strategy.prefer_predication);

    var wasm_cpu = std.Target.Cpu.Model.generic(.wasm32).toCpu(.wasm32);
    wasm_cpu.features.addFeature(@intFromEnum(std.Target.wasm.Feature.simd128));
    const from_wasm_cpu = targetFeaturesFromCpu(wasm_cpu);
    try std.testing.expect(from_wasm_cpu.wasm_simd128);
    try std.testing.expect(from_wasm_cpu.preferWide());
    try std.testing.expectEqual(PlatformClass.wasm_simd128, platformStrategyFromFeatures(from_wasm_cpu).class);

    var rvv_cpu = std.Target.Cpu.Model.generic(.riscv64).toCpu(.riscv64);
    rvv_cpu.features.addFeature(@intFromEnum(std.Target.riscv.Feature.v));
    rvv_cpu.features.addFeature(@intFromEnum(std.Target.riscv.Feature.zvl256b));
    const from_rvv_cpu = targetFeaturesFromCpu(rvv_cpu);
    try std.testing.expect(from_rvv_cpu.riscv_v);
    try std.testing.expect(from_rvv_cpu.riscv_zvl256b);
    try std.testing.expect(from_rvv_cpu.preferWide());
    const rvv_strategy = platformStrategyFromFeatures(from_rvv_cpu);
    try std.testing.expectEqual(PlatformClass.riscv_v, rvv_strategy.class);
    try std.testing.expectEqual(@as(usize, 256), rvv_strategy.recommended_vector_bits);
    try std.testing.expect(rvv_strategy.prefer_predication);

    const dispatch = dispatchFeaturesFromTarget(u32, parsed, 256);
    try std.testing.expect(dispatch.native_lanes >= 1);
    try std.testing.expect(dispatch.max_lanes >= dispatch.native_lanes);
    try std.testing.expect(dispatch.prefer_wide);

    const runtime = runtimeTargetFeatures(std.testing.io);
    try std.testing.expectEqual(runtime.anySimd(), runtimeTargetFeatures(std.testing.io).anySimd());
    switch (builtin.os.tag) {
        .linux, .macos, .windows => switch (builtin.cpu.arch) {
            .x86, .x86_64, .arm, .aarch64, .aarch64_be => {
                try std.testing.expect(detectRuntimeTargetFeatures(std.testing.io) != null);
            },
            else => {},
        },
        else => {},
    }
    const runtime_dispatch = dispatchFeaturesFromRuntime(u32, std.testing.io, 256);
    try std.testing.expect(runtime_dispatch.native_lanes >= 1);
    try std.testing.expect(runtime_dispatch.max_lanes >= runtime_dispatch.native_lanes);

    _ = targetFeaturesFromEnv("ZEV_TEST_RUNTIME_FEATURES_DO_NOT_SET");
}

test "descriptor and lane selection" {
    const D128 = FixedD(f32, 128);
    try std.testing.expectEqual(@as(usize, 4), D128.lane_count);
    try std.testing.expectEqual(@as(usize, 16), D128.byte_count);

    const N = NativeD(u8);
    try std.testing.expect(N.lane_count >= 1);

    const Capped128 = CappedD(u32, 128);
    try std.testing.expect(Capped128.lane_count <= lanesForBits(u32, 128));
    try std.testing.expectEqual(Capped128.lane_count, Capped(u32, 128).lane_count);
    try std.testing.expectEqual([_]u32{1} ** Capped128.lane_count, Capped128.one().toArray());

    const half_lanes = fractionLaneCount(i16, 1, 2);
    const Half = FractionD(i16, 1, 2);
    try std.testing.expectEqual(@as(usize, half_lanes), Half.lane_count);
    try std.testing.expectEqual(Half.lane_count, Fraction(i16, 1, 2).lane_count);
    try std.testing.expect(Half.lane_count >= 1);
    try std.testing.expectEqual(@as(usize, @max(@as(usize, 1), NativeD(i16).lane_count / 2)), Half.lane_count);
}

test "load arithmetic reduce and store" {
    const V = Fixed(i32, 128);
    const a = V.load(&.{ 1, 2, 3, 4 });
    const b = V.iota(10, 10);
    const c = a.mul(b).addScalar(1);

    try std.testing.expectEqual([4]i32{ 11, 41, 91, 161 }, c.toArray());
    try std.testing.expectEqual([4]i32{ 9, 39, 89, 159 }, a.mulSub(b, V.splat(1)).toArray());
    try std.testing.expectEqual([4]i32{ -9, -39, -89, -159 }, a.negMulAdd(b, V.splat(1)).toArray());
    try std.testing.expectEqual([4]i32{ -11, -41, -91, -161 }, a.negMulSub(b, V.splat(1)).toArray());
    try std.testing.expectEqual(@as(i32, 304), c.reduceAdd());
    try std.testing.expectEqual(@as(i32, 11), c.reduceMin());
    try std.testing.expectEqual(@as(i32, 161), c.reduceMax());
    try std.testing.expectEqual(@as(V.Index, 0), c.indexOfMin());
    try std.testing.expectEqual(@as(V.Index, 3), c.indexOfMax());

    var out = [_]i32{ 0, 0, 0, 0 };
    c.store(&out);
    try std.testing.expectEqual([4]i32{ 11, 41, 91, 161 }, out);

    const signed = V.fromArray(.{ -3, 0, 4, std.math.minInt(i32) });
    try std.testing.expectEqual([4]i32{ 3, 0, 4, std.math.minInt(i32) }, signed.abs().toArray());
    try std.testing.expectEqual([4]i32{ 3, 0, -4, 12 }, V.fromArray(.{ -3, 0, 4, -12 }).neg().toArray());
    try std.testing.expectEqual([4]u32{ 4_294_967_295, 9, 11, 0 }, V.fromArray(.{ std.math.minInt(i32), -7, 9, 0 }).absDiffAs(V.fromArray(.{ std.math.maxInt(i32), 2, -2, 0 }), u32).toArray());

    const F = Fixed(f32, 128);
    const fa = F.fromArray(.{ 1.5, -2.0, 4.0, -8.0 });
    const fb = F.splat(2.0);
    const fc = F.splat(0.5);
    try std.testing.expectEqual([4]f32{ 3.5, -3.5, 8.5, -15.5 }, fa.mulAdd(fb, fc).toArray());
    try std.testing.expectEqual([4]f32{ 2.5, -4.5, 7.5, -16.5 }, fa.mulSub(fb, fc).toArray());
    try std.testing.expectEqual([4]f32{ -2.5, 4.5, -7.5, 16.5 }, fa.negMulAdd(fb, fc).toArray());
    try std.testing.expectEqual([4]f32{ -3.5, 3.5, -8.5, 15.5 }, fa.negMulSub(fb, fc).toArray());
    try std.testing.expectEqual([4]f32{ 0.5, 4.0, 2.0, 10.0 }, fa.absDiffAs(fb, f32).toArray());
    const cancellation = F.fromArray(.{ 1.0e20, 1.0, -1.0e20, 3.0 });
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), cancellation.reduceAddCompensatedAs(f64), 0.00001);

    const U8 = Fixed(u8, 128);
    const small = U8.fromArray(.{ 250, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150 });
    const weights = U8.fromArray(.{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 });
    try std.testing.expectEqual(@as(u64, 1450), small.reduceAddAs(u64));
    try std.testing.expectEqual(@as(u64, 13850), small.dotAs(weights, u64));
}

test "complex vector helpers" {
    const C = ComplexVec(f32, 4);
    const a = C.fromArrays(.{ 1.0, 2.0, -1.0, 0.5 }, .{ 2.0, -1.0, 3.0, 4.0 });
    const b = C.fromArrays(.{ 3.0, -2.0, 0.5, 1.5 }, .{ -1.0, 4.0, 2.0, -0.5 });

    const sum = a.add(b);
    try std.testing.expectEqual([4]f32{ 4.0, 0.0, -0.5, 2.0 }, sum.re.toArray());
    try std.testing.expectEqual([4]f32{ 1.0, 3.0, 5.0, 3.5 }, sum.im.toArray());

    const diff = a.sub(b);
    try std.testing.expectEqual([4]f32{ -2.0, 4.0, -1.5, -1.0 }, diff.re.toArray());
    try std.testing.expectEqual([4]f32{ 3.0, -5.0, 1.0, 4.5 }, diff.im.toArray());

    const product = a.mul(b);
    try std.testing.expectEqual([4]f32{ 5.0, 0.0, -6.5, 2.75 }, product.re.toArray());
    try std.testing.expectEqual([4]f32{ 5.0, 10.0, -0.5, 5.75 }, product.im.toArray());

    const conj = a.conj();
    try std.testing.expectEqual(a.re.toArray(), conj.re.toArray());
    try std.testing.expectEqual([4]f32{ -2.0, 1.0, -3.0, -4.0 }, conj.im.toArray());

    try std.testing.expectEqual([4]f32{ 5.0, 5.0, 10.0, 16.25 }, a.abs2().toArray());
    try std.testing.expectEqual([4]f32{ 6.0, 1.0, -5.5, 3.75 }, a.mulAdd(b, C.splat(1.0, 1.0)).re.toArray());
    try std.testing.expectEqual([4]f32{ 6.0, 11.0, 0.5, 6.75 }, a.mulAdd(b, C.splat(1.0, 1.0)).im.toArray());

    var stored = [_]f32{0} ** (C.lane_count * 2);
    a.storeInterleaved(&stored);
    try std.testing.expectEqual([8]f32{ 1.0, 2.0, 2.0, -1.0, -1.0, 3.0, 0.5, 4.0 }, stored);
    const loaded = C.loadInterleaved(&stored);
    try std.testing.expectEqual(a.re.toArray(), loaded.re.toArray());
    try std.testing.expectEqual(a.im.toArray(), loaded.im.toArray());
}

test "map helpers" {
    const V = Fixed(i32, 128);
    const values = V.fromArray(.{ -3, 0, 4, -5 });
    const rhs = V.fromArray(.{ -4, 1, 2, -6 });
    try std.testing.expectEqual([4]i32{ 9, 0, 16, 25 }, values.map(squareI32).toArray());
    try std.testing.expectEqual([4]u32{ 0, 0, 1, 0 }, values.mapTo(u32, isPositiveI32).toArray());
    try std.testing.expectEqual([4]i32{ -1, -1, 16, -1 }, values.mapWhere(values.gt(V.zero()), squareI32, V.splat(-1)).toArray());
    try std.testing.expectEqual([4]bool{ false, false, true, false }, values.maskFrom(isPositiveBoolI32).toArray());
    try std.testing.expectEqual(@as(V.MaskType.Count, 1), values.countWhere(isPositiveBoolI32));
    try std.testing.expect(values.anyWhere(isPositiveBoolI32));
    try std.testing.expect(!values.allWhere(isPositiveBoolI32));
    const positive_mask = values.maskFrom(isPositiveBoolI32);
    try std.testing.expectEqual([4]bool{ false, false, true, false }, values.zipMask(rhs, lhsPositiveAndRhsPositiveI32).toArray());
    try std.testing.expectEqual(@as(i32, 4), values.reduceAddWhere(positive_mask));
    try std.testing.expectEqual(@as(i64, 4), values.reduceAddWhereAs(positive_mask, i64));
    try std.testing.expectEqual(@as(i32, 8), values.dotWhere(rhs, positive_mask));
    try std.testing.expectEqual(@as(i64, 8), values.dotWhereAs(rhs, positive_mask, i64));
    try std.testing.expectEqual([4]u32{ 0, 0, 2, 0 }, values.absDiffWhereAs(rhs, positive_mask, u32).toArray());
    try std.testing.expectEqual(@as(u32, 2), values.absDiffSumWhereAs(rhs, positive_mask, u32));
    try std.testing.expectEqual(@as(i32, 4), values.reduceMinWhere(positive_mask, std.math.maxInt(i32)));
    try std.testing.expectEqual(@as(i32, 4), values.reduceMaxWhere(positive_mask, std.math.minInt(i32)));
    try std.testing.expectEqual(@as(i32, 99), values.reduceMinWhere(V.MaskType.allFalse(), 99));
    try std.testing.expectEqual(@as(i32, -99), values.reduceMaxWhere(V.MaskType.allFalse(), -99));
    try std.testing.expectEqual(@as(i32, 50), values.mapReduce(i32, squareI32, .Add));
    try std.testing.expectEqual(@as(i32, 16), values.mapWhereReduce(values.gt(V.zero()), i32, squareI32, 0, .Add));
    try std.testing.expectEqual([4]i32{ -3, 1, 4, -5 }, values.zipWith(rhs, maxI32).toArray());
    try std.testing.expectEqual([4]u32{ 0, 1, 0, 0 }, values.zipWithTo(u32, rhs, lessThanI32).toArray());
    const filtered = values.filter(isPositiveBoolI32, -1);
    try std.testing.expectEqual(@as(usize, 1), filtered.count);
    try std.testing.expectEqual([4]i32{ 4, -1, -1, -1 }, filtered.vector.toArray());
    try std.testing.expectEqual(@as(i32, -4), values.fold(i32, 0, addToI32));
    try std.testing.expectEqual(@as(i32, 4), values.foldWhere(values.gt(V.zero()), i32, 0, addToI32));
    try std.testing.expectEqual([4]i32{ -5, -3, 0, 4 }, values.sortAsc().toArray());
    try std.testing.expectEqual([4]i32{ 4, 0, -3, -5 }, values.sortDesc().toArray());

    const F = Fixed(f32, 128);
    const fa = F.fromArray(.{ 1.0, -2.0, 3.0, 4.0 });
    const fb = F.fromArray(.{ 2.0, 1.0, 1.0, 10.0 });
    const fmask = fa.gt(F.zero());
    try std.testing.expectApproxEqAbs(@as(f64, 30.0), fa.squaredNormAs(f64), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 26.0), fa.squaredNormWhereAs(fmask, f64), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), fa.squaredDistanceAs(fb, f64), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 41.0), fa.squaredDistanceWhereAs(fb, fmask, f64), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 12.0), fa.manhattanDistanceAs(fb, f64), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 9.0), fa.manhattanDistanceWhereAs(fb, fmask, f64), 0.00001);
}

test "slice pipeline helpers" {
    @setEvalBranchQuota(100_000);
    const V = Fixed(i32, 128);
    const input = [_]i32{ -3, 0, 4, -5, 6, 7, -8, 9, 10 };
    const rhs = [_]i32{ 10, 20, -1, 2, 3, 4, 5, -6, 7 };

    var mapped = [_]i32{0} ** input.len;
    V.mapSlice(&input, &mapped, squareI32);
    try std.testing.expectEqual([_]i32{ 9, 0, 16, 25, 36, 49, 64, 81, 100 }, mapped);
    try std.testing.expectEqual(@as(?usize, input.len), V.mapSliceChecked(&input, &mapped, squareI32));
    try std.testing.expectEqual(@as(?usize, null), V.mapSliceChecked(&input, mapped[0 .. input.len - 1], squareI32));

    var mapped_to = [_]u32{0} ** input.len;
    V.mapSliceTo(u32, &input, &mapped_to, isPositiveI32);
    try std.testing.expectEqual([_]u32{ 0, 0, 1, 0, 1, 1, 0, 1, 1 }, mapped_to);
    try std.testing.expectEqual(@as(?usize, input.len), V.mapSliceToChecked(u32, &input, &mapped_to, isPositiveI32));
    try std.testing.expectEqual(@as(?usize, null), V.mapSliceToChecked(u32, &input, mapped_to[0 .. input.len - 1], isPositiveI32));

    var mapped_where = [_]i32{0} ** input.len;
    V.mapSliceWhere(&input, &mapped_where, isPositiveBoolI32, squareI32, -1);
    try std.testing.expectEqual([_]i32{ -1, -1, 16, -1, 36, 49, -1, 81, 100 }, mapped_where);
    try std.testing.expectEqual(@as(?usize, input.len), V.mapSliceWhereChecked(&input, &mapped_where, isPositiveBoolI32, squareI32, -1));
    try std.testing.expectEqual(@as(?usize, null), V.mapSliceWhereChecked(&input, mapped_where[0 .. input.len - 1], isPositiveBoolI32, squareI32, -1));

    var zipped = [_]i32{0} ** input.len;
    V.zipSlice(&input, &rhs, &zipped, addI32);
    try std.testing.expectEqual([_]i32{ 7, 20, 3, -3, 9, 11, -3, 3, 17 }, zipped);
    try std.testing.expectEqual(@as(?usize, input.len), V.zipSliceChecked(&input, &rhs, &zipped, addI32));
    try std.testing.expectEqual(@as(?usize, null), V.zipSliceChecked(&input, rhs[0 .. input.len - 1], &zipped, addI32));
    try std.testing.expectEqual(@as(?usize, null), V.zipSliceChecked(&input, &rhs, zipped[0 .. input.len - 1], addI32));

    var zipped_to = [_]u32{0} ** input.len;
    V.zipSliceTo(u32, &input, &rhs, &zipped_to, lessThanI32);
    try std.testing.expectEqual([_]u32{ 1, 1, 0, 1, 0, 0, 1, 0, 0 }, zipped_to);
    try std.testing.expectEqual(@as(?usize, input.len), V.zipSliceToChecked(u32, &input, &rhs, &zipped_to, lessThanI32));
    try std.testing.expectEqual(@as(?usize, null), V.zipSliceToChecked(u32, &input, rhs[0 .. input.len - 1], &zipped_to, lessThanI32));
    try std.testing.expectEqual(@as(?usize, null), V.zipSliceToChecked(u32, &input, &rhs, zipped_to[0 .. input.len - 1], lessThanI32));

    try std.testing.expectEqual(@as(i32, 20), V.foldSlice(&input, i32, 0, addToI32));
    try std.testing.expectEqual(@as(i32, 36), V.foldSliceWhere(&input, isPositiveBoolI32, i32, 0, addToI32));
    try std.testing.expectEqual(@as(i64, 36), V.sumSliceWhereAs(&input, isPositiveBoolI32, i64));
    try std.testing.expectEqual(@as(i64, 17), V.sumSliceInRangeAs(&input, 0, 9, i64));
    try std.testing.expectEqual(@as(i64, 26), V.sumSliceInClosedRangeAs(&input, 0, 9, i64));
    try std.testing.expectEqual(@as(i64, 0), V.sumSliceInRangeAs(&input, 9, 0, i64));
    try std.testing.expectEqual(@as(?i32, 4), V.minSliceWhere(&input, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?i32, 10), V.maxSliceWhere(&input, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?i32, 0), V.minSliceInRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?i32, 7), V.maxSliceInRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?i32, 0), V.minSliceInClosedRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?i32, 9), V.maxSliceInClosedRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?i32, null), V.minSliceInRange(&input, 9, 0));
    try std.testing.expectEqual(@as(?i32, null), V.maxSliceInClosedRange(&input, 9, 0));
    try std.testing.expectEqual(@as(?usize, 2), V.minSliceIndexWhere(&input, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?usize, 8), V.maxSliceIndexWhere(&input, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?usize, 1), V.minSliceIndexInRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?usize, 5), V.maxSliceIndexInRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?usize, 1), V.minSliceIndexInClosedRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?usize, 7), V.maxSliceIndexInClosedRange(&input, 0, 9));
    try std.testing.expectEqual(@as(?usize, null), V.minSliceIndexInRange(&input, 9, 0));
    try std.testing.expectEqual(@as(?usize, null), V.maxSliceIndexInClosedRange(&input, 9, 0));
    try std.testing.expectEqual(@as(?i32, null), V.minSliceWhere(&input, greaterThan100I32));
    try std.testing.expectEqual(@as(?i32, null), V.maxSliceWhere(&input, greaterThan100I32));
    try std.testing.expectEqual(@as(?usize, null), V.minSliceIndexWhere(&input, greaterThan100I32));
    try std.testing.expectEqual(@as(?usize, null), V.maxSliceIndexWhere(&input, greaterThan100I32));
    try std.testing.expectEqual(@as(?usize, 4), V.minSliceIndexWhere(&[_]i32{ 4, -2, 4, -2, 3 }, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?usize, 0), V.maxSliceIndexWhere(&[_]i32{ 4, -2, 4, -2, 3 }, isPositiveBoolI32));
    try std.testing.expectEqual(@as(i64, 116), V.dotSliceWhereAs(&input, &rhs, lhsPositiveAndRhsPositiveI32, i64));
    try std.testing.expectEqual(@as(u32, 82), V.absDiffSliceSumAs(&input, &rhs, u32));
    try std.testing.expectEqual(@as(u32, 9), V.absDiffSliceSumWhereAs(&input, &rhs, lhsPositiveAndRhsPositiveI32, u32));
    var scanned_add = [_]i32{0} ** input.len;
    try std.testing.expectEqual(@as(i32, 21), V.scanSliceAdd(&input, &scanned_add, 1));
    try std.testing.expectEqual([_]i32{ -2, -2, 2, -3, 3, 10, 2, 11, 21 }, scanned_add);
    try std.testing.expectEqual(@as(?i32, 21), V.scanSliceAddChecked(&input, &scanned_add, 1));
    try std.testing.expectEqual(@as(?i32, null), V.scanSliceAddChecked(&input, scanned_add[0 .. input.len - 1], 1));
    try std.testing.expectEqual(@as(?i32, 7), V.scanSliceAddChecked(&[_]i32{}, scanned_add[0..0], 7));
    var scanned_min = [_]i32{0} ** input.len;
    try std.testing.expectEqual(@as(i32, -8), V.scanSliceMin(&input, &scanned_min, 5));
    try std.testing.expectEqual([_]i32{ -3, -3, -3, -5, -5, -5, -8, -8, -8 }, scanned_min);
    try std.testing.expectEqual(@as(?i32, -8), V.scanSliceMinChecked(&input, &scanned_min, 5));
    try std.testing.expectEqual(@as(?i32, null), V.scanSliceMinChecked(&input, scanned_min[0 .. input.len - 1], 5));
    var scanned_max = [_]i32{0} ** input.len;
    try std.testing.expectEqual(@as(i32, 10), V.scanSliceMax(&input, &scanned_max, -10));
    try std.testing.expectEqual([_]i32{ -3, 0, 4, 4, 6, 7, 7, 9, 10 }, scanned_max);
    try std.testing.expectEqual(@as(?i32, 10), V.scanSliceMaxChecked(&input, &scanned_max, -10));
    try std.testing.expectEqual(@as(?i32, null), V.scanSliceMaxChecked(&input, scanned_max[0 .. input.len - 1], -10));
    try std.testing.expectEqual(@as(usize, 5), V.countSliceWhere(&input, isPositiveBoolI32));
    try std.testing.expect(V.anySliceWhere(&input, isPositiveBoolI32));
    try std.testing.expect(!V.allSliceWhere(&input, isPositiveBoolI32));
    try std.testing.expect(V.allSliceWhere(&[_]i32{ 1, 2, 3, 4, 5 }, isPositiveBoolI32));
    try std.testing.expect(V.anySliceEq(&input, 6));
    try std.testing.expect(!V.anySliceEq(&input, 42));
    try std.testing.expect(V.anySliceNe(&input, 0));
    try std.testing.expect(!V.anySliceNe(&[_]i32{ 7, 7, 7 }, 7));
    try std.testing.expect(V.anySliceLt(&input, -7));
    try std.testing.expect(V.anySliceLe(&input, -8));
    try std.testing.expect(V.anySliceGt(&input, 9));
    try std.testing.expect(V.anySliceGe(&input, 10));
    try std.testing.expect(V.allSliceEq(&[_]i32{ 5, 5, 5 }, 5));
    try std.testing.expect(!V.allSliceEq(&input, 0));
    try std.testing.expect(V.allSliceNe(&[_]i32{ 1, 2, 3 }, 0));
    try std.testing.expect(V.allSliceLt(&[_]i32{ -3, -2, -1 }, 0));
    try std.testing.expect(V.allSliceLe(&[_]i32{ -3, 0, 0 }, 0));
    try std.testing.expect(V.allSliceGt(&[_]i32{ 1, 2, 3 }, 0));
    try std.testing.expect(V.allSliceGe(&[_]i32{ 0, 2, 3 }, 0));
    try std.testing.expect(V.allSliceEq(&[_]i32{}, 5));
    try std.testing.expect(!V.anySliceEq(&[_]i32{}, 5));
    try std.testing.expectEqual(@as(?usize, 2), V.firstSliceIndexWhere(&input, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?usize, 8), V.lastSliceIndexWhere(&input, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?usize, 4), V.firstSliceIndexEq(&input, 6));
    try std.testing.expectEqual(@as(?usize, 4), V.lastSliceIndexEq(&input, 6));
    try std.testing.expectEqual(@as(?usize, 0), V.firstSliceIndexNe(&input, 0));
    try std.testing.expectEqual(@as(?usize, 8), V.lastSliceIndexNe(&input, 0));
    try std.testing.expectEqual(@as(?usize, 0), V.firstSliceIndexLt(&input, 0));
    try std.testing.expectEqual(@as(?usize, 6), V.lastSliceIndexLt(&input, 0));
    try std.testing.expectEqual(@as(?usize, 0), V.firstSliceIndexLe(&input, 0));
    try std.testing.expectEqual(@as(?usize, 6), V.lastSliceIndexLe(&input, 0));
    try std.testing.expectEqual(@as(?usize, 7), V.firstSliceIndexGt(&input, 8));
    try std.testing.expectEqual(@as(?usize, 8), V.lastSliceIndexGt(&input, 8));
    try std.testing.expectEqual(@as(?usize, 7), V.firstSliceIndexGe(&input, 9));
    try std.testing.expectEqual(@as(?usize, 8), V.lastSliceIndexGe(&input, 9));
    try std.testing.expectEqual(@as(?usize, 4), V.firstSliceIndexInRange(&input, 5, 10));
    try std.testing.expectEqual(@as(?usize, 7), V.lastSliceIndexInRange(&input, 5, 10));
    try std.testing.expectEqual(@as(?usize, 4), V.firstSliceIndexInClosedRange(&input, 5, 10));
    try std.testing.expectEqual(@as(?usize, 8), V.lastSliceIndexInClosedRange(&input, 5, 10));
    try std.testing.expectEqual(@as(?usize, null), V.firstSliceIndexInRange(&input, 10, 5));
    try std.testing.expectEqual(@as(?usize, null), V.lastSliceIndexInClosedRange(&input, 10, 5));
    try std.testing.expectEqual(@as(?usize, null), V.firstSliceIndexWhere(&input, greaterThan100I32));
    try std.testing.expectEqual(@as(?usize, null), V.lastSliceIndexWhere(&input, greaterThan100I32));
    try std.testing.expectEqual(@as(?usize, null), V.firstSliceIndexEq(&input, 100));
    try std.testing.expectEqual(@as(?usize, null), V.lastSliceIndexEq(&input, 100));
    var positive_indexes = [_]usize{0} ** input.len;
    const positive_index_count = V.findSliceIndexesWhere(&input, &positive_indexes, isPositiveBoolI32);
    try std.testing.expectEqual(@as(usize, 5), positive_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 2, 4, 5, 7, 8 }, positive_indexes[0..positive_index_count]);
    try std.testing.expectEqual(@as(?usize, 5), V.findSliceIndexesWhereChecked(&input, &positive_indexes, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesWhereChecked(&input, positive_indexes[0..4], isPositiveBoolI32));
    try std.testing.expectEqual(@as(usize, 0), V.findSliceIndexesWhere(&input, &positive_indexes, greaterThan100I32));
    try std.testing.expectEqual(@as(?usize, 0), V.findSliceIndexesWhereChecked(&input, positive_indexes[0..0], greaterThan100I32));
    const eq_zero_index_count = V.findSliceIndexesEq(&input, &positive_indexes, 0);
    try std.testing.expectEqual(@as(usize, 1), eq_zero_index_count);
    try std.testing.expectEqualSlices(usize, &.{1}, positive_indexes[0..eq_zero_index_count]);
    try std.testing.expectEqual(@as(?usize, 1), V.findSliceIndexesEqChecked(&input, positive_indexes[0..1], 0));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesEqChecked(&input, positive_indexes[0..0], 0));
    const ne_zero_index_count = V.findSliceIndexesNe(&input, &positive_indexes, 0);
    try std.testing.expectEqual(@as(usize, 8), ne_zero_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2, 3, 4, 5, 6, 7, 8 }, positive_indexes[0..ne_zero_index_count]);
    try std.testing.expectEqual(@as(?usize, 8), V.findSliceIndexesNeChecked(&input, positive_indexes[0..8], 0));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesNeChecked(&input, positive_indexes[0..7], 0));
    const lt_zero_index_count = V.findSliceIndexesLt(&input, &positive_indexes, 0);
    try std.testing.expectEqual(@as(usize, 3), lt_zero_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 0, 3, 6 }, positive_indexes[0..lt_zero_index_count]);
    try std.testing.expectEqual(@as(?usize, 3), V.findSliceIndexesLtChecked(&input, positive_indexes[0..3], 0));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesLtChecked(&input, positive_indexes[0..2], 0));
    const le_zero_index_count = V.findSliceIndexesLe(&input, &positive_indexes, 0);
    try std.testing.expectEqual(@as(usize, 4), le_zero_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 3, 6 }, positive_indexes[0..le_zero_index_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.findSliceIndexesLeChecked(&input, positive_indexes[0..4], 0));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesLeChecked(&input, positive_indexes[0..3], 0));
    const gt_zero_index_count = V.findSliceIndexesGt(&input, &positive_indexes, 0);
    try std.testing.expectEqual(@as(usize, 5), gt_zero_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 2, 4, 5, 7, 8 }, positive_indexes[0..gt_zero_index_count]);
    try std.testing.expectEqual(@as(?usize, 5), V.findSliceIndexesGtChecked(&input, positive_indexes[0..5], 0));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesGtChecked(&input, positive_indexes[0..4], 0));
    const ge_nine_index_count = V.findSliceIndexesGe(&input, &positive_indexes, 9);
    try std.testing.expectEqual(@as(usize, 2), ge_nine_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 7, 8 }, positive_indexes[0..ge_nine_index_count]);
    try std.testing.expectEqual(@as(?usize, 2), V.findSliceIndexesGeChecked(&input, positive_indexes[0..2], 9));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesGeChecked(&input, positive_indexes[0..1], 9));
    const range_index_count = V.findSliceIndexesInRange(&input, &positive_indexes, 5, 10);
    try std.testing.expectEqual(@as(usize, 3), range_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 4, 5, 7 }, positive_indexes[0..range_index_count]);
    try std.testing.expectEqual(@as(?usize, 3), V.findSliceIndexesInRangeChecked(&input, positive_indexes[0..3], 5, 10));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesInRangeChecked(&input, positive_indexes[0..2], 5, 10));
    const closed_range_index_count = V.findSliceIndexesInClosedRange(&input, &positive_indexes, 5, 10);
    try std.testing.expectEqual(@as(usize, 4), closed_range_index_count);
    try std.testing.expectEqualSlices(usize, &.{ 4, 5, 7, 8 }, positive_indexes[0..closed_range_index_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.findSliceIndexesInClosedRangeChecked(&input, positive_indexes[0..4], 5, 10));
    try std.testing.expectEqual(@as(?usize, null), V.findSliceIndexesInClosedRangeChecked(&input, positive_indexes[0..3], 5, 10));
    try std.testing.expectEqual(@as(usize, 0), V.findSliceIndexesInRange(&input, &positive_indexes, 10, 5));
    try std.testing.expectEqual(@as(?usize, 0), V.findSliceIndexesInRangeChecked(&input, positive_indexes[0..0], 10, 5));
    try std.testing.expectEqual(@as(?usize, 6), V.minSliceIndex(&input));
    try std.testing.expectEqual(@as(?usize, 8), V.maxSliceIndex(&input));
    try std.testing.expectEqual(@as(?usize, null), V.minSliceIndex(&[_]i32{}));
    try std.testing.expectEqual(@as(?usize, null), V.maxSliceIndex(&[_]i32{}));
    const minmax_indexes = V.minMaxSliceIndexes(&input);
    try std.testing.expect(minmax_indexes != null);
    try std.testing.expectEqual(@as(usize, 6), minmax_indexes.?.min_index);
    try std.testing.expectEqual(@as(usize, 8), minmax_indexes.?.max_index);
    try std.testing.expectEqual(@as(?V.MinMaxIndexes, null), V.minMaxSliceIndexes(&[_]i32{}));
    const extrema = V.extremaSlice(&input);
    try std.testing.expect(extrema != null);
    try std.testing.expectEqual(@as(i32, -8), extrema.?.min_value);
    try std.testing.expectEqual(@as(usize, 6), extrema.?.min_index);
    try std.testing.expectEqual(@as(i32, 10), extrema.?.max_value);
    try std.testing.expectEqual(@as(usize, 8), extrema.?.max_index);
    const tied_extrema = V.extremaSlice(&[_]i32{ 4, -2, 4, -2, 3 });
    try std.testing.expect(tied_extrema != null);
    try std.testing.expectEqual(@as(i32, -2), tied_extrema.?.min_value);
    try std.testing.expectEqual(@as(usize, 1), tied_extrema.?.min_index);
    try std.testing.expectEqual(@as(i32, 4), tied_extrema.?.max_value);
    try std.testing.expectEqual(@as(usize, 0), tied_extrema.?.max_index);
    try std.testing.expectEqual(@as(?V.Extrema, null), V.extremaSlice(&[_]i32{}));

    var filtered = [_]i32{0} ** input.len;
    const count = V.filterSlice(&input, &filtered, isPositiveBoolI32);
    try std.testing.expectEqual(@as(usize, 5), count);
    try std.testing.expectEqualSlices(i32, &.{ 4, 6, 7, 9, 10 }, filtered[0..count]);
    var filtered_exact = [_]i32{0} ** 5;
    try std.testing.expectEqual(@as(?usize, 5), V.filterSliceChecked(&input, &filtered_exact, isPositiveBoolI32));
    try std.testing.expectEqualSlices(i32, &.{ 4, 6, 7, 9, 10 }, &filtered_exact);
    try std.testing.expectEqual(@as(?usize, null), V.filterSliceChecked(&input, filtered_exact[0..4], isPositiveBoolI32));
    const range_filtered_count = V.filterSliceInRange(&input, &filtered, 0, 9);
    try std.testing.expectEqual(@as(usize, 4), range_filtered_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7 }, filtered[0..range_filtered_count]);
    var range_filtered_exact = [_]i32{0} ** 4;
    try std.testing.expectEqual(@as(?usize, 4), V.filterSliceInRangeChecked(&input, &range_filtered_exact, 0, 9));
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7 }, &range_filtered_exact);
    try std.testing.expectEqual(@as(?usize, null), V.filterSliceInRangeChecked(&input, range_filtered_exact[0..3], 0, 9));
    const closed_range_filtered_count = V.filterSliceInClosedRange(&input, &filtered, 0, 9);
    try std.testing.expectEqual(@as(usize, 5), closed_range_filtered_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7, 9 }, filtered[0..closed_range_filtered_count]);
    try std.testing.expectEqual(@as(?usize, 5), V.filterSliceInClosedRangeChecked(&input, &filtered_exact, 0, 9));
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7, 9 }, &filtered_exact);
    try std.testing.expectEqual(@as(?usize, null), V.filterSliceInClosedRangeChecked(&input, filtered_exact[0..4], 0, 9));
    try std.testing.expectEqual(@as(usize, 0), V.filterSliceInRange(&input, &filtered, 9, 0));
    try std.testing.expectEqual(@as(?usize, 0), V.filterSliceInRangeChecked(&input, filtered[0..0], 9, 0));

    var map_filtered = [_]i32{0} ** input.len;
    const map_filter_count = V.mapFilterSlice(&input, &map_filtered, squareI32, greaterThan20I32);
    try std.testing.expectEqual(@as(usize, 6), map_filter_count);
    const expected_map_filtered = [_]i32{ 25, 36, 49, 64, 81, 100 };
    try std.testing.expectEqualSlices(i32, expected_map_filtered[0..map_filter_count], map_filtered[0..map_filter_count]);
    var map_filtered_exact = [_]i32{0} ** expected_map_filtered.len;
    try std.testing.expectEqual(@as(?usize, expected_map_filtered.len), V.mapFilterSliceChecked(&input, &map_filtered_exact, squareI32, greaterThan20I32));
    try std.testing.expectEqualSlices(i32, &expected_map_filtered, &map_filtered_exact);
    try std.testing.expectEqual(@as(?usize, null), V.mapFilterSliceChecked(&input, map_filtered_exact[0 .. expected_map_filtered.len - 1], squareI32, greaterThan20I32));

    var partition_true = [_]i32{0} ** input.len;
    var partition_false = [_]i32{0} ** input.len;
    const partition_counts = V.partitionSlice(&input, &partition_true, &partition_false, isPositiveBoolI32);
    try std.testing.expectEqual(@as(usize, 5), partition_counts.true_count);
    try std.testing.expectEqual(@as(usize, 4), partition_counts.false_count);
    try std.testing.expectEqualSlices(i32, &.{ 4, 6, 7, 9, 10 }, partition_true[0..partition_counts.true_count]);
    try std.testing.expectEqualSlices(i32, &.{ -3, 0, -5, -8 }, partition_false[0..partition_counts.false_count]);
    var partition_true_exact = [_]i32{0} ** 5;
    var partition_false_exact = [_]i32{0} ** 4;
    const checked_partition_counts = V.partitionSliceChecked(&input, &partition_true_exact, &partition_false_exact, isPositiveBoolI32).?;
    try std.testing.expectEqual(@as(usize, 5), checked_partition_counts.true_count);
    try std.testing.expectEqual(@as(usize, 4), checked_partition_counts.false_count);
    try std.testing.expectEqualSlices(i32, &.{ 4, 6, 7, 9, 10 }, &partition_true_exact);
    try std.testing.expectEqualSlices(i32, &.{ -3, 0, -5, -8 }, &partition_false_exact);
    try std.testing.expectEqual(@as(?V.PartitionCounts, null), V.partitionSliceChecked(&input, partition_true_exact[0..4], &partition_false_exact, isPositiveBoolI32));
    try std.testing.expectEqual(@as(?V.PartitionCounts, null), V.partitionSliceChecked(&input, &partition_true_exact, partition_false_exact[0..3], isPositiveBoolI32));
    const range_partition_counts = V.partitionSliceInRange(&input, &partition_true, &partition_false, 0, 9);
    try std.testing.expectEqual(@as(usize, 4), range_partition_counts.true_count);
    try std.testing.expectEqual(@as(usize, 5), range_partition_counts.false_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7 }, partition_true[0..range_partition_counts.true_count]);
    try std.testing.expectEqualSlices(i32, &.{ -3, -5, -8, 9, 10 }, partition_false[0..range_partition_counts.false_count]);
    var range_partition_true_exact = [_]i32{0} ** 4;
    var range_partition_false_exact = [_]i32{0} ** 5;
    const checked_range_partition_counts = V.partitionSliceInRangeChecked(&input, &range_partition_true_exact, &range_partition_false_exact, 0, 9).?;
    try std.testing.expectEqual(@as(usize, 4), checked_range_partition_counts.true_count);
    try std.testing.expectEqual(@as(usize, 5), checked_range_partition_counts.false_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7 }, &range_partition_true_exact);
    try std.testing.expectEqualSlices(i32, &.{ -3, -5, -8, 9, 10 }, &range_partition_false_exact);
    try std.testing.expectEqual(@as(?V.PartitionCounts, null), V.partitionSliceInRangeChecked(&input, range_partition_true_exact[0..3], &range_partition_false_exact, 0, 9));
    try std.testing.expectEqual(@as(?V.PartitionCounts, null), V.partitionSliceInRangeChecked(&input, &range_partition_true_exact, range_partition_false_exact[0..4], 0, 9));
    const closed_range_partition_counts = V.partitionSliceInClosedRange(&input, &partition_true, &partition_false, 0, 9);
    try std.testing.expectEqual(@as(usize, 5), closed_range_partition_counts.true_count);
    try std.testing.expectEqual(@as(usize, 4), closed_range_partition_counts.false_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7, 9 }, partition_true[0..closed_range_partition_counts.true_count]);
    try std.testing.expectEqualSlices(i32, &.{ -3, -5, -8, 10 }, partition_false[0..closed_range_partition_counts.false_count]);
    const checked_closed_partition_counts = V.partitionSliceInClosedRangeChecked(&input, &partition_true_exact, &partition_false_exact, 0, 9).?;
    try std.testing.expectEqual(@as(usize, 5), checked_closed_partition_counts.true_count);
    try std.testing.expectEqual(@as(usize, 4), checked_closed_partition_counts.false_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, 4, 6, 7, 9 }, &partition_true_exact);
    try std.testing.expectEqualSlices(i32, &.{ -3, -5, -8, 10 }, &partition_false_exact);
    try std.testing.expectEqual(@as(?V.PartitionCounts, null), V.partitionSliceInClosedRangeChecked(&input, partition_true_exact[0..4], &partition_false_exact, 0, 9));
    try std.testing.expectEqual(@as(?V.PartitionCounts, null), V.partitionSliceInClosedRangeChecked(&input, &partition_true_exact, partition_false_exact[0..3], 0, 9));

    var sorted_asc = input;
    V.sortSliceAsc(&sorted_asc);
    try std.testing.expectEqual([_]i32{ -8, -5, -3, 0, 4, 6, 7, 9, 10 }, sorted_asc);
    var sorted_desc = input;
    V.sortSliceDesc(&sorted_desc);
    try std.testing.expectEqual([_]i32{ 10, 9, 7, 6, 4, 0, -3, -5, -8 }, sorted_desc);

    const runs = [_]i32{ 1, 1, 1, 2, 2, 3, 3, 3, 3, -1, -1, 4 };
    var run_values = [_]i32{0} ** runs.len;
    var run_counts = [_]usize{0} ** runs.len;
    const run_count = V.runLengthEncodeSlice(&runs, &run_values, &run_counts);
    try std.testing.expectEqual(@as(usize, 5), run_count);
    try std.testing.expectEqualSlices(i32, &.{ 1, 2, 3, -1, 4 }, run_values[0..run_count]);
    try std.testing.expectEqualSlices(usize, &.{ 3, 2, 4, 2, 1 }, run_counts[0..run_count]);
    try std.testing.expectEqual(@as(?usize, 5), V.runLengthEncodeSliceChecked(&runs, &run_values, &run_counts));
    try std.testing.expectEqual(@as(?usize, null), V.runLengthEncodeSliceChecked(&runs, run_values[0 .. runs.len - 1], &run_counts));
    try std.testing.expectEqual(@as(?usize, null), V.runLengthEncodeSliceChecked(&runs, &run_values, run_counts[0 .. runs.len - 1]));
    try std.testing.expectEqual(@as(usize, 0), V.runLengthEncodeSlice(&[_]i32{}, &run_values, &run_counts));
    try std.testing.expectEqual(@as(?usize, 0), V.runLengthEncodeSliceChecked(&[_]i32{}, &[_]i32{}, &[_]usize{}));

    const sorted_dupes = [_]i32{ -3, -3, 0, 4, 4, 7, 7, 7, 9 };
    try std.testing.expect(V.isSortedSliceAsc(&sorted_dupes));
    try std.testing.expect(!V.isStrictlySortedSliceAsc(&sorted_dupes));
    try std.testing.expect(V.isStrictlySortedSliceAsc(&[_]i32{ -3, 0, 4, 7, 9 }));
    try std.testing.expect(!V.isSortedUniqueSliceAsc(&sorted_dupes));
    try std.testing.expect(V.isSortedUniqueSliceAsc(&[_]i32{ -3, 0, 4, 7, 9 }));
    try std.testing.expect(!V.isSortedSliceAsc(&[_]i32{ -3, 4, 0 }));
    try std.testing.expect(V.isSortedSliceAsc(&[_]i32{}));
    try std.testing.expectEqual(@as(usize, 3), V.lowerBoundSortedSlice(&sorted_dupes, 4));
    try std.testing.expectEqual(@as(usize, 5), V.upperBoundSortedSlice(&sorted_dupes, 4));
    try std.testing.expectEqual(@as(usize, 5), V.lowerBoundSortedSlice(&sorted_dupes, 5));
    try std.testing.expectEqual(@as(usize, 0), V.lowerBoundSortedSlice(&sorted_dupes, -4));
    try std.testing.expectEqual(sorted_dupes.len, V.upperBoundSortedSlice(&sorted_dupes, 100));
    try std.testing.expectEqual(@as(?usize, 3), V.lowerBoundSortedSliceChecked(&sorted_dupes, 4));
    try std.testing.expectEqual(@as(?usize, 5), V.upperBoundSortedSliceChecked(&sorted_dupes, 4));
    try std.testing.expectEqual(@as(?usize, null), V.lowerBoundSortedSliceChecked(&[_]i32{ -3, 4, 0 }, 4));
    const sevens = V.equalRangeSortedSlice(&sorted_dupes, 7);
    try std.testing.expectEqual(@as(usize, 5), sevens.start);
    try std.testing.expectEqual(@as(usize, 8), sevens.end);
    try std.testing.expectEqual(@as(usize, 3), sevens.len());
    try std.testing.expect(!sevens.isEmpty());
    const checked_sevens = V.equalRangeSortedSliceChecked(&sorted_dupes, 7).?;
    try std.testing.expectEqual(@as(usize, 5), checked_sevens.start);
    try std.testing.expectEqual(@as(usize, 8), checked_sevens.end);
    const missing = V.equalRangeSortedSlice(&sorted_dupes, 5);
    try std.testing.expectEqual(@as(usize, 5), missing.start);
    try std.testing.expectEqual(@as(usize, 5), missing.end);
    try std.testing.expect(missing.isEmpty());
    try std.testing.expect(V.containsSortedSlice(&sorted_dupes, 4));
    try std.testing.expect(!V.containsSortedSlice(&sorted_dupes, 5));
    try std.testing.expectEqual(@as(?bool, true), V.containsSortedSliceChecked(&sorted_dupes, 4));
    try std.testing.expectEqual(@as(?bool, false), V.containsSortedSliceChecked(&sorted_dupes, 5));
    try std.testing.expectEqual(@as(?bool, null), V.containsSortedSliceChecked(&[_]i32{ -3, 4, 0 }, 4));
    const sorted_desc_dupes = [_]i32{ 9, 7, 7, 7, 4, 4, 0, -3, -3 };
    try std.testing.expect(V.isSortedSliceDesc(&sorted_desc_dupes));
    try std.testing.expect(!V.isStrictlySortedSliceDesc(&sorted_desc_dupes));
    try std.testing.expect(V.isStrictlySortedSliceDesc(&[_]i32{ 9, 7, 4, 0, -3 }));
    try std.testing.expect(!V.isSortedUniqueSliceDesc(&sorted_desc_dupes));
    try std.testing.expect(V.isSortedUniqueSliceDesc(&[_]i32{ 9, 7, 4, 0, -3 }));
    try std.testing.expect(!V.isSortedSliceDesc(&[_]i32{ 9, 4, 7 }));
    try std.testing.expect(V.isStrictlySortedSliceDesc(&[_]i32{}));
    try std.testing.expectEqual(@as(usize, 4), V.lowerBoundSortedSliceDesc(&sorted_desc_dupes, 4));
    try std.testing.expectEqual(@as(usize, 6), V.upperBoundSortedSliceDesc(&sorted_desc_dupes, 4));
    try std.testing.expectEqual(@as(usize, 6), V.lowerBoundSortedSliceDesc(&sorted_desc_dupes, 3));
    try std.testing.expectEqual(@as(usize, 0), V.lowerBoundSortedSliceDesc(&sorted_desc_dupes, 10));
    try std.testing.expectEqual(sorted_desc_dupes.len, V.upperBoundSortedSliceDesc(&sorted_desc_dupes, -4));
    try std.testing.expectEqual(@as(?usize, 4), V.lowerBoundSortedSliceDescChecked(&sorted_desc_dupes, 4));
    try std.testing.expectEqual(@as(?usize, 6), V.upperBoundSortedSliceDescChecked(&sorted_desc_dupes, 4));
    try std.testing.expectEqual(@as(?usize, null), V.lowerBoundSortedSliceDescChecked(&[_]i32{ 9, 4, 7 }, 4));
    const desc_sevens = V.equalRangeSortedSliceDesc(&sorted_desc_dupes, 7);
    try std.testing.expectEqual(@as(usize, 1), desc_sevens.start);
    try std.testing.expectEqual(@as(usize, 4), desc_sevens.end);
    try std.testing.expectEqual(@as(usize, 3), desc_sevens.len());
    try std.testing.expect(!desc_sevens.isEmpty());
    const checked_desc_sevens = V.equalRangeSortedSliceDescChecked(&sorted_desc_dupes, 7).?;
    try std.testing.expectEqual(@as(usize, 1), checked_desc_sevens.start);
    try std.testing.expectEqual(@as(usize, 4), checked_desc_sevens.end);
    const desc_missing = V.equalRangeSortedSliceDesc(&sorted_desc_dupes, 5);
    try std.testing.expectEqual(@as(usize, 4), desc_missing.start);
    try std.testing.expectEqual(@as(usize, 4), desc_missing.end);
    try std.testing.expect(desc_missing.isEmpty());
    try std.testing.expect(V.containsSortedSliceDesc(&sorted_desc_dupes, 4));
    try std.testing.expect(!V.containsSortedSliceDesc(&sorted_desc_dupes, 5));
    try std.testing.expectEqual(@as(?bool, true), V.containsSortedSliceDescChecked(&sorted_desc_dupes, 4));
    try std.testing.expectEqual(@as(?bool, false), V.containsSortedSliceDescChecked(&sorted_desc_dupes, 5));
    try std.testing.expectEqual(@as(?bool, null), V.containsSortedSliceDescChecked(&[_]i32{ 9, 4, 7 }, 4));
    const set_lhs = [_]i32{ -5, -3, 0, 4, 9 };
    const set_rhs = [_]i32{ -4, -3, 4, 7, 9, 10 };
    var set_output = [_]i32{0} ** (set_lhs.len + set_rhs.len);
    const intersection_count = V.intersectSortedUniqueSlice(&set_lhs, &set_rhs, &set_output);
    try std.testing.expectEqual(@as(usize, 3), intersection_count);
    try std.testing.expectEqualSlices(i32, &.{ -3, 4, 9 }, set_output[0..intersection_count]);
    try std.testing.expectEqual(@as(?usize, 3), V.intersectSortedUniqueSliceChecked(&set_lhs, &set_rhs, &set_output));
    const union_count = V.unionSortedUniqueSlice(&set_lhs, &set_rhs, &set_output);
    try std.testing.expectEqual(@as(usize, 8), union_count);
    try std.testing.expectEqualSlices(i32, &.{ -5, -4, -3, 0, 4, 7, 9, 10 }, set_output[0..union_count]);
    try std.testing.expectEqual(@as(?usize, 8), V.unionSortedUniqueSliceChecked(&set_lhs, &set_rhs, &set_output));
    const difference_count = V.differenceSortedUniqueSlice(&set_lhs, &set_rhs, &set_output);
    try std.testing.expectEqual(@as(usize, 2), difference_count);
    try std.testing.expectEqualSlices(i32, &.{ -5, 0 }, set_output[0..difference_count]);
    try std.testing.expectEqual(@as(?usize, 2), V.differenceSortedUniqueSliceChecked(&set_lhs, &set_rhs, &set_output));
    try std.testing.expectEqual(@as(?usize, null), V.intersectSortedUniqueSliceChecked(&sorted_dupes, &set_rhs, &set_output));
    try std.testing.expectEqual(@as(?usize, null), V.unionSortedUniqueSliceChecked(&set_lhs, &[_]i32{ -4, 7, 4 }, &set_output));
    try std.testing.expectEqual(@as(?usize, null), V.differenceSortedUniqueSliceChecked(&[_]i32{ -5, -5, 0 }, &set_rhs, &set_output));
    const set_lhs_desc = [_]i32{ 9, 4, 0, -3, -5 };
    const set_rhs_desc = [_]i32{ 10, 9, 7, 4, -3, -4 };
    const desc_intersection_count = V.intersectSortedUniqueSliceDesc(&set_lhs_desc, &set_rhs_desc, &set_output);
    try std.testing.expectEqual(@as(usize, 3), desc_intersection_count);
    try std.testing.expectEqualSlices(i32, &.{ 9, 4, -3 }, set_output[0..desc_intersection_count]);
    try std.testing.expectEqual(@as(?usize, 3), V.intersectSortedUniqueSliceDescChecked(&set_lhs_desc, &set_rhs_desc, &set_output));
    const desc_union_count = V.unionSortedUniqueSliceDesc(&set_lhs_desc, &set_rhs_desc, &set_output);
    try std.testing.expectEqual(@as(usize, 8), desc_union_count);
    try std.testing.expectEqualSlices(i32, &.{ 10, 9, 7, 4, 0, -3, -4, -5 }, set_output[0..desc_union_count]);
    try std.testing.expectEqual(@as(?usize, 8), V.unionSortedUniqueSliceDescChecked(&set_lhs_desc, &set_rhs_desc, &set_output));
    const desc_difference_count = V.differenceSortedUniqueSliceDesc(&set_lhs_desc, &set_rhs_desc, &set_output);
    try std.testing.expectEqual(@as(usize, 2), desc_difference_count);
    try std.testing.expectEqualSlices(i32, &.{ 0, -5 }, set_output[0..desc_difference_count]);
    try std.testing.expectEqual(@as(?usize, 2), V.differenceSortedUniqueSliceDescChecked(&set_lhs_desc, &set_rhs_desc, &set_output));
    try std.testing.expectEqual(@as(?usize, null), V.intersectSortedUniqueSliceDescChecked(&sorted_desc_dupes, &set_rhs_desc, &set_output));
    try std.testing.expectEqual(@as(?usize, null), V.unionSortedUniqueSliceDescChecked(&set_lhs_desc, &[_]i32{ 10, 4, 7 }, &set_output));
    try std.testing.expectEqual(@as(?usize, null), V.differenceSortedUniqueSliceDescChecked(&[_]i32{ 9, 9, 4 }, &set_rhs_desc, &set_output));
    try std.testing.expectEqual(@as(usize, 0), V.intersectSortedUniqueSlice(&[_]i32{}, &set_rhs, &set_output));
    const empty_union_count = V.unionSortedUniqueSlice(&[_]i32{}, &set_rhs, &set_output);
    try std.testing.expectEqual(set_rhs.len, empty_union_count);
    try std.testing.expectEqualSlices(i32, &set_rhs, set_output[0..empty_union_count]);
    var unique_sorted = [_]i32{0} ** sorted_dupes.len;
    const unique_sorted_count = V.uniqueSortedSlice(&sorted_dupes, &unique_sorted);
    try std.testing.expectEqual(@as(usize, 5), unique_sorted_count);
    try std.testing.expectEqualSlices(i32, &.{ -3, 0, 4, 7, 9 }, unique_sorted[0..unique_sorted_count]);
    try std.testing.expectEqual(@as(?usize, 5), V.uniqueSortedSliceChecked(&sorted_dupes, &unique_sorted));
    try std.testing.expectEqual(@as(?usize, null), V.uniqueSortedSliceChecked(&[_]i32{ -3, 4, 0 }, &unique_sorted));
    try std.testing.expectEqual(@as(usize, 0), V.uniqueSortedSlice(&[_]i32{}, &unique_sorted));
    try std.testing.expectEqual(@as(usize, 5), V.distinctCountSortedSlice(&sorted_dupes));
    try std.testing.expectEqual(@as(?usize, 5), V.distinctCountSortedSliceChecked(&sorted_dupes));
    try std.testing.expectEqual(@as(?usize, null), V.distinctCountSortedSliceChecked(&[_]i32{ -3, 4, 0 }));
    try std.testing.expectEqual(@as(usize, 0), V.distinctCountSortedSlice(&[_]i32{}));
    var unique_sorted_desc = [_]i32{0} ** sorted_desc_dupes.len;
    const unique_sorted_desc_count = V.uniqueSortedSliceDesc(&sorted_desc_dupes, &unique_sorted_desc);
    try std.testing.expectEqual(@as(usize, 5), unique_sorted_desc_count);
    try std.testing.expectEqualSlices(i32, &.{ 9, 7, 4, 0, -3 }, unique_sorted_desc[0..unique_sorted_desc_count]);
    try std.testing.expectEqual(@as(?usize, 5), V.uniqueSortedSliceDescChecked(&sorted_desc_dupes, &unique_sorted_desc));
    try std.testing.expectEqual(@as(?usize, null), V.uniqueSortedSliceDescChecked(&[_]i32{ 9, 4, 7 }, &unique_sorted_desc));
    try std.testing.expectEqual(@as(usize, 5), V.distinctCountSortedSliceDesc(&sorted_desc_dupes));
    try std.testing.expectEqual(@as(?usize, 5), V.distinctCountSortedSliceDescChecked(&sorted_desc_dupes));
    try std.testing.expectEqual(@as(?usize, null), V.distinctCountSortedSliceDescChecked(&[_]i32{ 9, 4, 7 }));
    var in_place_unique = sorted_dupes;
    const in_place_unique_count = V.uniqueSortedSlice(&in_place_unique, &in_place_unique);
    try std.testing.expectEqual(@as(usize, 5), in_place_unique_count);
    try std.testing.expectEqualSlices(i32, &.{ -3, 0, 4, 7, 9 }, in_place_unique[0..in_place_unique_count]);

    const histogram_input = [_]i32{ 4, -1, 4, 2, -1, 4, 2, 7, 7, 7 };
    var histogram_scratch = [_]i32{0} ** histogram_input.len;
    var histogram_values = [_]i32{0} ** histogram_input.len;
    var histogram_counts = [_]usize{0} ** histogram_input.len;
    const histogram_count = V.histogramSlice(&histogram_input, &histogram_scratch, &histogram_values, &histogram_counts);
    try std.testing.expectEqual(@as(usize, 4), histogram_count);
    try std.testing.expectEqualSlices(i32, &.{ -1, 2, 4, 7 }, histogram_values[0..histogram_count]);
    try std.testing.expectEqualSlices(usize, &.{ 2, 2, 3, 3 }, histogram_counts[0..histogram_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.histogramSliceChecked(&histogram_input, &histogram_scratch, &histogram_values, &histogram_counts));
    try std.testing.expectEqual(@as(?usize, null), V.histogramSliceChecked(&histogram_input, histogram_scratch[0 .. histogram_input.len - 1], &histogram_values, &histogram_counts));
    try std.testing.expectEqual(@as(?usize, null), V.histogramSliceChecked(&histogram_input, &histogram_scratch, histogram_values[0 .. histogram_input.len - 1], &histogram_counts));
    const sorted_mode = V.modeSortedSlice(&histogram_scratch);
    try std.testing.expect(sorted_mode != null);
    try std.testing.expectEqual(@as(i32, 4), sorted_mode.?.value);
    try std.testing.expectEqual(@as(usize, 3), sorted_mode.?.count);
    const checked_sorted_mode = V.modeSortedSliceChecked(&histogram_scratch);
    try std.testing.expect(checked_sorted_mode != null);
    try std.testing.expectEqual(@as(i32, 4), checked_sorted_mode.?.value);
    try std.testing.expectEqual(@as(?V.Mode, null), V.modeSortedSliceChecked(&[_]i32{ 4, -1, 4 }));
    const sorted_desc_mode_input = [_]i32{ 7, 7, 7, 4, 4, 4, 2, 2, -1, -1 };
    const sorted_desc_mode = V.modeSortedSliceDesc(&sorted_desc_mode_input);
    try std.testing.expect(sorted_desc_mode != null);
    try std.testing.expectEqual(@as(i32, 7), sorted_desc_mode.?.value);
    try std.testing.expectEqual(@as(usize, 3), sorted_desc_mode.?.count);
    const checked_sorted_desc_mode = V.modeSortedSliceDescChecked(&sorted_desc_mode_input);
    try std.testing.expect(checked_sorted_desc_mode != null);
    try std.testing.expectEqual(@as(i32, 7), checked_sorted_desc_mode.?.value);
    try std.testing.expectEqual(@as(?V.Mode, null), V.modeSortedSliceDescChecked(&[_]i32{ 7, 4, 7 }));
    var unique_scratch = [_]i32{0} ** histogram_input.len;
    var unique_values = [_]i32{0} ** histogram_input.len;
    const unique_count = V.uniqueSlice(&histogram_input, &unique_scratch, &unique_values);
    try std.testing.expectEqual(@as(usize, 4), unique_count);
    try std.testing.expectEqualSlices(i32, &.{ -1, 2, 4, 7 }, unique_values[0..unique_count]);
    try std.testing.expectEqual(@as(usize, 4), V.distinctCountSlice(&histogram_input, &unique_scratch));
    const mode = V.modeSlice(&histogram_input, &unique_scratch);
    try std.testing.expect(mode != null);
    try std.testing.expectEqual(@as(i32, 4), mode.?.value);
    try std.testing.expectEqual(@as(usize, 3), mode.?.count);
    const checked_mode = V.modeSliceChecked(&histogram_input, &unique_scratch);
    try std.testing.expect(checked_mode != null);
    try std.testing.expectEqual(@as(i32, 4), checked_mode.?.value);
    try std.testing.expectEqual(@as(?V.Mode, null), V.modeSliceChecked(&histogram_input, unique_scratch[0 .. histogram_input.len - 1]));
    const tied_mode = V.modeSlice(&[_]i32{ 5, 1, 5, 1 }, &unique_scratch);
    try std.testing.expect(tied_mode != null);
    try std.testing.expectEqual(@as(i32, 1), tied_mode.?.value);
    try std.testing.expectEqual(@as(usize, 2), tied_mode.?.count);
    try std.testing.expectEqual(@as(?V.Mode, null), V.modeSlice(&[_]i32{}, &unique_scratch));
    var topk_scratch = [_]i32{0} ** histogram_input.len;
    var topk_values = [_]i32{0} ** histogram_input.len;
    const top3_asc_count = V.topKSliceAsc(&histogram_input, &topk_scratch, &topk_values, 3);
    try std.testing.expectEqual(@as(usize, 3), top3_asc_count);
    try std.testing.expectEqualSlices(i32, &.{ -1, -1, 2 }, topk_values[0..top3_asc_count]);
    try std.testing.expectEqual(@as(?usize, 3), V.topKSliceAscChecked(&histogram_input, &topk_scratch, &topk_values, 3));
    try std.testing.expectEqual(@as(?usize, null), V.topKSliceAscChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], &topk_values, 3));
    try std.testing.expectEqual(@as(?usize, null), V.topKSliceAscChecked(&histogram_input, &topk_scratch, topk_values[0..2], 3));
    const top4_desc_count = V.topKSliceDesc(&histogram_input, &topk_scratch, &topk_values, 4);
    try std.testing.expectEqual(@as(usize, 4), top4_desc_count);
    try std.testing.expectEqualSlices(i32, &.{ 7, 7, 7, 4 }, topk_values[0..top4_desc_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.topKSliceDescChecked(&histogram_input, &topk_scratch, &topk_values, 4));
    try std.testing.expectEqual(@as(?usize, null), V.topKSliceDescChecked(&histogram_input, &topk_scratch, topk_values[0..3], 4));
    try std.testing.expectEqual(@as(usize, 0), V.topKSliceAsc(&histogram_input, &topk_scratch, &topk_values, 0));
    try std.testing.expectEqual(@as(?usize, 0), V.topKSliceAscChecked(&histogram_input, &topk_scratch, &topk_values, 0));
    const partial_value_input = [_]i32{ 2, 9, 4, 9, -1, 8, 8, 7, 9, 1, 6, 8, 5, 3, 0, 7 };
    var partial_value_scratch = [_]i32{0} ** partial_value_input.len;
    var partial_values = [_]i32{0} ** partial_value_input.len;
    const partial_desc_value_count = V.topKSliceDesc(&partial_value_input, &partial_value_scratch, &partial_values, 3);
    try std.testing.expectEqual(@as(usize, 3), partial_desc_value_count);
    try std.testing.expectEqualSlices(i32, &.{ 9, 9, 9 }, partial_values[0..partial_desc_value_count]);
    var topk_indexes_scratch = [_]usize{0} ** histogram_input.len;
    var topk_indexes = [_]usize{0} ** histogram_input.len;
    const top3_asc_indexes_count = V.topKSliceIndexesAsc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes, 3);
    try std.testing.expectEqual(@as(usize, 3), top3_asc_indexes_count);
    try std.testing.expectEqualSlices(usize, &.{ 1, 4, 3 }, topk_indexes[0..top3_asc_indexes_count]);
    try std.testing.expectEqual(@as(?usize, 3), V.topKSliceIndexesAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes, 3));
    try std.testing.expectEqual(@as(?usize, null), V.topKSliceIndexesAscChecked(&histogram_input, &topk_scratch, topk_indexes_scratch[0 .. histogram_input.len - 1], &topk_indexes, 3));
    try std.testing.expectEqual(@as(?usize, null), V.topKSliceIndexesAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, topk_indexes[0..2], 3));
    const top4_desc_indexes_count = V.topKSliceIndexesDesc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes, 4);
    try std.testing.expectEqual(@as(usize, 4), top4_desc_indexes_count);
    try std.testing.expectEqualSlices(usize, &.{ 7, 8, 9, 0 }, topk_indexes[0..top4_desc_indexes_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.topKSliceIndexesDescChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes, 4));
    try std.testing.expectEqual(@as(?usize, null), V.topKSliceIndexesDescChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], &topk_indexes_scratch, &topk_indexes, 4));
    try std.testing.expectEqual(@as(usize, 0), V.topKSliceIndexesAsc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes, 0));
    try std.testing.expectEqual(@as(?usize, 0), V.topKSliceIndexesAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes, 0));
    const partial_desc_input = [_]i32{ 2, 9, 4, 9, -1, 8, 8, 7, 9, 1, 6, 8, 5, 3, 0, 7 };
    var partial_scratch = [_]i32{0} ** partial_desc_input.len;
    var partial_index_scratch = [_]usize{0} ** partial_desc_input.len;
    var partial_indexes = [_]usize{0} ** partial_desc_input.len;
    const partial_desc_count = V.topKSliceIndexesDesc(&partial_desc_input, &partial_scratch, &partial_index_scratch, &partial_indexes, 3);
    try std.testing.expectEqual(@as(usize, 3), partial_desc_count);
    try std.testing.expectEqualSlices(usize, &.{ 1, 3, 8 }, partial_indexes[0..partial_desc_count]);
    const argsort_asc_count = V.argsortSliceAsc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes);
    try std.testing.expectEqual(histogram_input.len, argsort_asc_count);
    try std.testing.expectEqualSlices(usize, &.{ 1, 4, 3, 6, 0, 2, 5, 7, 8, 9 }, topk_indexes[0..argsort_asc_count]);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.argsortSliceAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes));
    try std.testing.expectEqual(@as(?usize, null), V.argsortSliceAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, topk_indexes[0 .. histogram_input.len - 1]));
    const argsort_desc_count = V.argsortSliceDesc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes);
    try std.testing.expectEqual(histogram_input.len, argsort_desc_count);
    try std.testing.expectEqualSlices(usize, &.{ 7, 8, 9, 0, 2, 5, 3, 6, 1, 4 }, topk_indexes[0..argsort_desc_count]);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.argsortSliceDescChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &topk_indexes));
    try std.testing.expectEqual(@as(?usize, null), V.argsortSliceDescChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], &topk_indexes_scratch, &topk_indexes));
    try std.testing.expectEqual(@as(usize, 0), V.argsortSliceAsc(&[_]i32{}, &topk_scratch, &topk_indexes_scratch, &topk_indexes));
    try std.testing.expectEqual(@as(?usize, 0), V.argsortSliceAscChecked(&[_]i32{}, &topk_scratch, &topk_indexes_scratch, &topk_indexes));
    var reordered_values = [_]i32{0} ** histogram_input.len;
    const reordered_count = V.gatherSliceByIndexes(&histogram_input, topk_indexes[0..argsort_desc_count], &reordered_values);
    try std.testing.expectEqual(histogram_input.len, reordered_count);
    try std.testing.expectEqualSlices(i32, &.{ 7, 7, 7, 4, 4, 4, 2, 2, -1, -1 }, &reordered_values);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.gatherSliceByIndexesChecked(&histogram_input, topk_indexes[0..argsort_desc_count], &reordered_values));
    try std.testing.expectEqual(@as(?usize, null), V.gatherSliceByIndexesChecked(&histogram_input, &[_]usize{ 0, histogram_input.len }, &reordered_values));
    try std.testing.expectEqual(@as(?usize, null), V.gatherSliceByIndexesChecked(&histogram_input, &[_]usize{ 0, 1, 2 }, reordered_values[0..2]));
    var restored_values = [_]i32{0} ** histogram_input.len;
    const scattered_count = V.scatterSliceByIndexes(&reordered_values, topk_indexes[0..argsort_desc_count], &restored_values);
    try std.testing.expectEqual(histogram_input.len, scattered_count);
    try std.testing.expectEqualSlices(i32, &histogram_input, &restored_values);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.scatterSliceByIndexesChecked(&reordered_values, topk_indexes[0..argsort_desc_count], &restored_values));
    try std.testing.expectEqual(@as(?usize, null), V.scatterSliceByIndexesChecked(&reordered_values, topk_indexes[0 .. argsort_desc_count - 1], &restored_values));
    try std.testing.expectEqual(@as(?usize, null), V.scatterSliceByIndexesChecked(&[_]i32{ 1, 2 }, &[_]usize{ 0, restored_values.len }, &restored_values));
    var inverse_indexes = [_]usize{0} ** histogram_input.len;
    const inverse_count = V.invertIndexPermutation(topk_indexes[0..argsort_desc_count], &inverse_indexes);
    try std.testing.expectEqual(histogram_input.len, inverse_count);
    try std.testing.expectEqualSlices(usize, &.{ 3, 8, 4, 6, 9, 5, 7, 0, 1, 2 }, &inverse_indexes);
    var permutation_seen = [_]bool{false} ** histogram_input.len;
    try std.testing.expect(V.isIndexPermutation(topk_indexes[0..argsort_desc_count], &permutation_seen));
    const checked_inverse_count = V.invertIndexPermutationChecked(topk_indexes[0..argsort_desc_count], &permutation_seen, &inverse_indexes);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), checked_inverse_count);
    try std.testing.expectEqualSlices(usize, &.{ 3, 8, 4, 6, 9, 5, 7, 0, 1, 2 }, &inverse_indexes);
    var composed_indexes = [_]usize{0} ** histogram_input.len;
    const composed_identity_count = V.composeIndexMaps(topk_indexes[0..argsort_desc_count], &inverse_indexes, &composed_indexes);
    try std.testing.expectEqual(histogram_input.len, composed_identity_count);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 }, &composed_indexes);
    const checked_composed_count = V.composeIndexPermutationsChecked(&inverse_indexes, topk_indexes[0..argsort_desc_count], &permutation_seen, &composed_indexes);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), checked_composed_count);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 }, &composed_indexes);
    const duplicate_indexes = [_]usize{ 0, 1, 1, 3 };
    var small_seen = [_]bool{false} ** duplicate_indexes.len;
    var small_inverse = [_]usize{0} ** duplicate_indexes.len;
    var small_composed = [_]usize{0} ** duplicate_indexes.len;
    try std.testing.expect(!V.isIndexPermutation(&duplicate_indexes, &small_seen));
    try std.testing.expectEqual(@as(?usize, null), V.invertIndexPermutationChecked(&duplicate_indexes, &small_seen, &small_inverse));
    try std.testing.expectEqual(@as(?usize, null), V.composeIndexPermutationsChecked(&duplicate_indexes, &duplicate_indexes, &small_seen, &small_composed));
    const out_of_range_indexes = [_]usize{ 0, 1, 2, 4 };
    try std.testing.expect(!V.isIndexPermutation(&out_of_range_indexes, &small_seen));
    try std.testing.expectEqual(@as(?usize, null), V.invertIndexPermutationChecked(&out_of_range_indexes, &small_seen, &small_inverse));
    try std.testing.expectEqual(@as(?usize, null), V.composeIndexPermutationsChecked(&out_of_range_indexes, &out_of_range_indexes, &small_seen, &small_composed));
    try std.testing.expectEqual(@as(usize, 0), V.gatherSliceByIndexes(&histogram_input, &[_]usize{}, &reordered_values));
    try std.testing.expectEqual(@as(usize, 0), V.scatterSliceByIndexes(&[_]i32{}, &[_]usize{}, &restored_values));
    try std.testing.expectEqual(@as(?usize, 0), V.gatherSliceByIndexesChecked(&histogram_input, &[_]usize{}, &reordered_values));
    try std.testing.expectEqual(@as(?usize, 0), V.scatterSliceByIndexesChecked(&[_]i32{}, &[_]usize{}, &restored_values));
    try std.testing.expectEqual(@as(usize, 0), V.invertIndexPermutation(&[_]usize{}, &inverse_indexes));
    try std.testing.expect(V.isIndexPermutation(&[_]usize{}, &small_seen));
    try std.testing.expectEqual(@as(?usize, 0), V.invertIndexPermutationChecked(&[_]usize{}, &small_seen, &small_inverse));
    try std.testing.expectEqual(@as(?usize, 0), V.composeIndexPermutationsChecked(&[_]usize{}, &[_]usize{}, &small_seen, &small_composed));
    var ranks = [_]usize{0} ** histogram_input.len;
    const rank_asc_count = V.rankSliceAsc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks);
    try std.testing.expectEqual(histogram_input.len, rank_asc_count);
    try std.testing.expectEqualSlices(usize, &.{ 4, 0, 5, 2, 1, 6, 3, 7, 8, 9 }, &ranks);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.rankSliceAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(?usize, null), V.rankSliceAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, ranks[0 .. histogram_input.len - 1]));
    const rank_desc_count = V.rankSliceDesc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks);
    try std.testing.expectEqual(histogram_input.len, rank_desc_count);
    try std.testing.expectEqualSlices(usize, &.{ 3, 8, 4, 6, 9, 5, 7, 0, 1, 2 }, &ranks);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.rankSliceDescChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(?usize, null), V.rankSliceDescChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], &topk_indexes_scratch, &ranks));
    const dense_rank_asc_count = V.denseRankSliceAsc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks);
    try std.testing.expectEqual(histogram_input.len, dense_rank_asc_count);
    try std.testing.expectEqualSlices(usize, &.{ 2, 0, 2, 1, 0, 2, 1, 3, 3, 3 }, &ranks);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.denseRankSliceAscChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(?usize, null), V.denseRankSliceAscChecked(&histogram_input, &topk_scratch, topk_indexes_scratch[0 .. histogram_input.len - 1], &ranks));
    const dense_rank_desc_count = V.denseRankSliceDesc(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks);
    try std.testing.expectEqual(histogram_input.len, dense_rank_desc_count);
    try std.testing.expectEqualSlices(usize, &.{ 1, 3, 1, 2, 3, 1, 2, 0, 0, 0 }, &ranks);
    try std.testing.expectEqual(@as(?usize, histogram_input.len), V.denseRankSliceDescChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(?usize, null), V.denseRankSliceDescChecked(&histogram_input, &topk_scratch, &topk_indexes_scratch, ranks[0 .. histogram_input.len - 1]));
    try std.testing.expectEqual(@as(usize, 0), V.rankSliceAsc(&[_]i32{}, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(usize, 0), V.denseRankSliceAsc(&[_]i32{}, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(?usize, 0), V.rankSliceAscChecked(&[_]i32{}, &topk_scratch, &topk_indexes_scratch, &ranks));
    try std.testing.expectEqual(@as(?usize, 0), V.denseRankSliceDescChecked(&[_]i32{}, &topk_scratch, &topk_indexes_scratch, &ranks));
    const overlarge_top_count = V.topKSliceDesc(&histogram_input, &topk_scratch, &topk_values, histogram_input.len + 4);
    try std.testing.expectEqual(histogram_input.len, overlarge_top_count);
    try std.testing.expectEqual(@as(?i32, -1), V.selectSliceRank(&histogram_input, &topk_scratch, 0));
    try std.testing.expectEqual(@as(?i32, 4), V.selectSliceRank(&histogram_input, &topk_scratch, 5));
    try std.testing.expectEqual(@as(?i32, 7), V.selectSliceRank(&histogram_input, &topk_scratch, histogram_input.len - 1));
    try std.testing.expectEqual(@as(?i32, null), V.selectSliceRank(&histogram_input, &topk_scratch, histogram_input.len));
    try std.testing.expectEqual(@as(?i32, 4), V.selectSliceRankChecked(&histogram_input, &topk_scratch, 5));
    try std.testing.expectEqual(@as(?i32, null), V.selectSliceRankChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], 5));
    try std.testing.expectEqual(@as(?i32, 2), V.selectSliceRank(&partial_value_input, &partial_value_scratch, 3));
    try std.testing.expectEqual(@as(?i32, 9), V.selectSliceRank(&partial_value_input, &partial_value_scratch, partial_value_input.len - 2));
    try std.testing.expectEqual(@as(?i32, 4), V.medianLowerSlice(&histogram_input, &topk_scratch));
    try std.testing.expectEqual(@as(?i32, 4), V.medianUpperSlice(&histogram_input, &topk_scratch));
    try std.testing.expectEqual(@as(?i32, 4), V.medianLowerSliceChecked(&histogram_input, &topk_scratch));
    try std.testing.expectEqual(@as(?i32, null), V.medianUpperSliceChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1]));
    try std.testing.expectEqual(@as(?i32, 2), V.medianLowerSlice(&[_]i32{ 9, 1, 5, 2 }, &topk_scratch));
    try std.testing.expectEqual(@as(?i32, 5), V.medianUpperSlice(&[_]i32{ 9, 1, 5, 2 }, &topk_scratch));
    try std.testing.expectEqual(@as(?i32, null), V.medianLowerSlice(&[_]i32{}, &topk_scratch));
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), V.medianInterpolatedSliceAs(&[_]i32{ 9, 1, 5, 2 }, &topk_scratch, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), V.medianInterpolatedSliceAs(&histogram_input, &topk_scratch, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), V.medianInterpolatedSliceCheckedAs(&histogram_input, &topk_scratch, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.medianInterpolatedSliceCheckedAs(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], f64));
    try std.testing.expectEqual(@as(?f64, null), V.medianInterpolatedSliceAs(&[_]i32{}, &topk_scratch, f64));
    try std.testing.expectEqual(@as(?i32, 2), V.quantileLowerSlice(&histogram_input, &topk_scratch, 1, 4));
    try std.testing.expectEqual(@as(?i32, 2), V.quantileUpperSlice(&histogram_input, &topk_scratch, 1, 4));
    try std.testing.expectEqual(@as(?i32, 2), V.quantileLowerSliceChecked(&histogram_input, &topk_scratch, 1, 4));
    try std.testing.expectEqual(@as(?i32, null), V.quantileUpperSliceChecked(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], 1, 4));
    try std.testing.expectEqual(@as(?i32, 4), V.quantileLowerSlice(&histogram_input, &topk_scratch, 3, 4));
    try std.testing.expectEqual(@as(?i32, 7), V.quantileUpperSlice(&histogram_input, &topk_scratch, 3, 4));
    try std.testing.expectEqual(@as(?i32, -1), V.quantileLowerSlice(&histogram_input, &topk_scratch, 0, 1));
    try std.testing.expectEqual(@as(?i32, 7), V.quantileUpperSlice(&histogram_input, &topk_scratch, 1, 1));
    try std.testing.expectEqual(@as(?i32, null), V.quantileLowerSlice(&histogram_input, &topk_scratch, 1, 0));
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), V.quantileInterpolatedSliceAs(&histogram_input, &topk_scratch, 1, 4, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), V.quantileInterpolatedSliceCheckedAs(&histogram_input, &topk_scratch, 1, 4, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.quantileInterpolatedSliceCheckedAs(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], 1, 4, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 6.25), V.quantileInterpolatedSliceAs(&histogram_input, &topk_scratch, 3, 4, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), V.quantileInterpolatedSliceAs(&[_]i32{ 1, 3, 5, 7 }, &topk_scratch, 1, 2, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, -1.0), V.quantileInterpolatedSliceAs(&histogram_input, &topk_scratch, 0, 1, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 7.0), V.quantileInterpolatedSliceAs(&histogram_input, &topk_scratch, 5, 4, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.quantileInterpolatedSliceAs(&histogram_input, &topk_scratch, 1, 0, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 4.25), V.interquartileRangeSliceAs(&histogram_input, &topk_scratch, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.25), V.interquartileRangeSliceCheckedAs(&histogram_input, &topk_scratch, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.interquartileRangeSliceCheckedAs(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], f64));
    try std.testing.expectApproxEqAbs(@as(f64, 23.0 / 6.0), V.trimmedMeanSliceAs(&histogram_input, &topk_scratch, 2, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 23.0 / 6.0), V.trimmedMeanSliceCheckedAs(&histogram_input, &topk_scratch, 2, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.trimmedMeanSliceCheckedAs(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], 2, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 4.1), V.winsorizedMeanSliceAs(&histogram_input, &topk_scratch, 2, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.1), V.winsorizedMeanSliceCheckedAs(&histogram_input, &topk_scratch, 2, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.winsorizedMeanSliceCheckedAs(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], 2, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 4.25), V.trimmedMeanSliceAs(&[_]i32{ 9, 1, 5, 2 }, &topk_scratch, 0, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.interquartileRangeSliceAs(&[_]i32{}, &topk_scratch, f64));
    try std.testing.expectEqual(@as(?f64, null), V.trimmedMeanSliceAs(&[_]i32{ 9, 1, 5, 2 }, &topk_scratch, 2, f64));
    try std.testing.expectEqual(@as(?f64, null), V.winsorizedMeanSliceAs(&[_]i32{}, &topk_scratch, 0, f64));
    var deviation_scratch = [_]f64{0} ** histogram_input.len;
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), V.medianAbsoluteDeviationSliceAs(&histogram_input, &topk_scratch, f64, &deviation_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), V.medianAbsoluteDeviationSliceCheckedAs(&histogram_input, &topk_scratch, f64, &deviation_scratch).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.medianAbsoluteDeviationSliceCheckedAs(&histogram_input, topk_scratch[0 .. histogram_input.len - 1], f64, &deviation_scratch));
    try std.testing.expectEqual(@as(?f64, null), V.medianAbsoluteDeviationSliceCheckedAs(&histogram_input, &topk_scratch, f64, deviation_scratch[0 .. histogram_input.len - 1]));
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), V.medianAbsoluteDeviationSliceAs(&[_]i32{ 1, 2, 100 }, &topk_scratch, f64, &deviation_scratch).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), V.medianAbsoluteDeviationSliceAs(&[_]i32{}, &topk_scratch, f64, &deviation_scratch));

    const grouped_keys = [_]i32{ -1, -1, 2, 2, 4, 4, 4, 7, 7, 7 };
    const grouped_values = [_]i32{ 10, 20, 1, 2, 3, 4, 5, 6, 7, 8 };
    var grouped_out_keys = [_]i32{0} ** grouped_keys.len;
    var grouped_out_sums = [_]i64{0} ** grouped_keys.len;
    const grouped_count = V.runLengthSumSliceAs(i64, &grouped_keys, &grouped_values, &grouped_out_keys, &grouped_out_sums);
    try std.testing.expectEqual(@as(usize, 4), grouped_count);
    try std.testing.expectEqualSlices(i32, &.{ -1, 2, 4, 7 }, grouped_out_keys[0..grouped_count]);
    try std.testing.expectEqualSlices(i64, &.{ 30, 3, 12, 21 }, grouped_out_sums[0..grouped_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.runLengthSumSliceCheckedAs(i64, &grouped_keys, &grouped_values, &grouped_out_keys, &grouped_out_sums));
    try std.testing.expectEqual(@as(?usize, null), V.runLengthSumSliceCheckedAs(i64, &grouped_keys, grouped_values[0 .. grouped_keys.len - 1], &grouped_out_keys, &grouped_out_sums));
    try std.testing.expectEqual(@as(usize, 0), V.runLengthSumSliceAs(i64, &[_]i32{}, &[_]i32{}, &grouped_out_keys, &grouped_out_sums));
    try std.testing.expectEqual(@as(?usize, 0), V.runLengthSumSliceCheckedAs(i64, &[_]i32{}, &[_]i32{}, &[_]i32{}, &[_]i64{}));

    const unsorted_group_keys = [_]i32{ 4, -1, 4, 2, -1, 4, 2, 7, 7, 7 };
    const unsorted_group_values = [_]i32{ 3, 10, 4, 1, 20, 5, 2, 6, 7, 8 };
    var scratch_group_keys = [_]i32{0} ** unsorted_group_keys.len;
    var scratch_group_values = [_]i32{0} ** unsorted_group_keys.len;
    var group_sum_keys = [_]i32{0} ** unsorted_group_keys.len;
    var group_sums = [_]i64{0} ** unsorted_group_keys.len;
    const unsorted_group_count = V.groupBySumSliceAs(
        i64,
        &unsorted_group_keys,
        &unsorted_group_values,
        &scratch_group_keys,
        &scratch_group_values,
        &group_sum_keys,
        &group_sums,
    );
    try std.testing.expectEqual(@as(usize, 4), unsorted_group_count);
    try std.testing.expectEqualSlices(i32, &.{ -1, 2, 4, 7 }, group_sum_keys[0..unsorted_group_count]);
    try std.testing.expectEqualSlices(i64, &.{ 30, 3, 12, 21 }, group_sums[0..unsorted_group_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.groupBySumSliceCheckedAs(i64, &unsorted_group_keys, &unsorted_group_values, &scratch_group_keys, &scratch_group_values, &group_sum_keys, &group_sums));
    try std.testing.expectEqual(@as(?usize, null), V.groupBySumSliceCheckedAs(i64, &unsorted_group_keys, unsorted_group_values[0 .. unsorted_group_keys.len - 1], &scratch_group_keys, &scratch_group_values, &group_sum_keys, &group_sums));

    var mapped_group_scratch_keys = [_]i32{0} ** unsorted_group_keys.len;
    var mapped_group_scratch_values = [_]i64{0} ** unsorted_group_keys.len;
    var mapped_group_keys = [_]i32{0} ** unsorted_group_keys.len;
    var mapped_group_sums = [_]i64{0} ** unsorted_group_keys.len;
    const mapped_group_count = V.groupByMapSumSliceAs(
        i64,
        &unsorted_group_keys,
        &unsorted_group_values,
        &mapped_group_scratch_keys,
        &mapped_group_scratch_values,
        &mapped_group_keys,
        &mapped_group_sums,
        squareI32ToI64,
    );
    try std.testing.expectEqual(@as(usize, 4), mapped_group_count);
    try std.testing.expectEqualSlices(i32, &.{ -1, 2, 4, 7 }, mapped_group_keys[0..mapped_group_count]);
    try std.testing.expectEqualSlices(i64, &.{ 500, 5, 50, 149 }, mapped_group_sums[0..mapped_group_count]);
    try std.testing.expectEqual(@as(?usize, 4), V.groupByMapSumSliceCheckedAs(i64, &unsorted_group_keys, &unsorted_group_values, &mapped_group_scratch_keys, &mapped_group_scratch_values, &mapped_group_keys, &mapped_group_sums, squareI32ToI64));
    try std.testing.expectEqual(@as(?usize, null), V.groupByMapSumSliceCheckedAs(i64, &unsorted_group_keys, &unsorted_group_values, mapped_group_scratch_keys[0 .. unsorted_group_keys.len - 1], &mapped_group_scratch_values, &mapped_group_keys, &mapped_group_sums, squareI32ToI64));

    const B = Fixed(u8, 128);
    const bytes = [_]u8{ 250, 10, 20, 30, 40, 50, 60, 70, 80 };
    const byte_weights = [_]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 9 };
    try std.testing.expectEqual(@as(u64, 610), B.sumSliceAs(&bytes, u64));
    try std.testing.expectEqual(@as(u64, 2650), B.dotSliceAs(&bytes, &byte_weights, u64));
    var adjacent_bytes = [_]i16{0} ** (bytes.len - 1);
    try std.testing.expectEqual(@as(usize, 8), B.adjacentDifferenceSliceAs(i16, &bytes, &adjacent_bytes));
    try std.testing.expectEqual([_]i16{ -240, 10, 10, 10, 10, 10, 10, 10 }, adjacent_bytes);
    try std.testing.expectEqual(@as(?usize, 8), B.adjacentDifferenceSliceCheckedAs(i16, &bytes, &adjacent_bytes));
    try std.testing.expectEqual(@as(?usize, null), B.adjacentDifferenceSliceCheckedAs(i16, &bytes, adjacent_bytes[0..7]));
    try std.testing.expectEqual(@as(usize, 0), B.adjacentDifferenceSliceAs(i16, &[_]u8{250}, &adjacent_bytes));
    try std.testing.expectEqual(@as(?usize, 0), B.adjacentDifferenceSliceCheckedAs(i16, &[_]u8{250}, adjacent_bytes[0..0]));
    var sliding_bytes = [_]u64{0} ** 7;
    try std.testing.expectEqual(@as(usize, 7), B.slidingSumSliceAs(u64, &bytes, &sliding_bytes, 3));
    try std.testing.expectEqual([7]u64{ 280, 60, 90, 120, 150, 180, 210 }, sliding_bytes);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingSumSliceCheckedAs(u64, &bytes, &sliding_bytes, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingSumSliceCheckedAs(u64, &bytes, sliding_bytes[0..6], 3));
    try std.testing.expectEqual(@as(usize, 0), B.slidingSumSliceAs(u64, &bytes, &sliding_bytes, 0));
    try std.testing.expectEqual(@as(usize, 0), B.slidingSumSliceAs(u64, &bytes, &sliding_bytes, bytes.len + 1));
    try std.testing.expectEqual(@as(?usize, 0), B.slidingSumSliceCheckedAs(u64, &bytes, sliding_bytes[0..0], 0));
    var sliding_mean = [_]f64{0} ** 7;
    var sliding_variance = [_]f64{0} ** 7;
    try std.testing.expectEqual(@as(usize, 7), B.slidingMeanSliceAs(f64, &bytes, &sliding_mean, 3));
    try std.testing.expectApproxEqAbs(@as(f64, 280.0 / 3.0), sliding_mean[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 20.0), sliding_mean[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 30.0), sliding_mean[2], 0.00001);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingMeanSliceCheckedAs(f64, &bytes, &sliding_mean, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMeanSliceCheckedAs(f64, &bytes, sliding_mean[0..6], 3));
    try std.testing.expectEqual(@as(usize, 7), B.slidingVarianceSliceAs(f64, &bytes, &sliding_variance, 3));
    try std.testing.expectApproxEqAbs(@as(f64, 12288.888888888889), sliding_variance[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 66.66666666666667), sliding_variance[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 66.66666666666667), sliding_variance[2], 0.00001);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingVarianceSliceCheckedAs(f64, &bytes, &sliding_variance, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingVarianceSliceCheckedAs(f64, &bytes, sliding_variance[0..6], 3));
    var sliding_stddev = [_]f64{0} ** 7;
    try std.testing.expectEqual(@as(usize, 7), B.slidingStddevSliceAs(f64, &bytes, &sliding_stddev, 3));
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 12288.888888888889)), sliding_stddev[0], 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 66.66666666666667)), sliding_stddev[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingStddevSliceCheckedAs(f64, &bytes, &sliding_stddev, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingStddevSliceCheckedAs(f64, &bytes, sliding_stddev[0..6], 3));
    @memset(&sliding_mean, 0);
    @memset(&sliding_variance, 0);
    try std.testing.expectEqual(@as(usize, 7), B.slidingMeanVarianceSliceAs(f64, &bytes, &sliding_mean, &sliding_variance, 3));
    try std.testing.expectApproxEqAbs(@as(f64, 280.0 / 3.0), sliding_mean[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 20.0), sliding_mean[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 12288.888888888889), sliding_variance[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 66.66666666666667), sliding_variance[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingMeanVarianceSliceCheckedAs(f64, &bytes, &sliding_mean, &sliding_variance, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMeanVarianceSliceCheckedAs(f64, &bytes, sliding_mean[0..6], &sliding_variance, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMeanVarianceSliceCheckedAs(f64, &bytes, &sliding_mean, sliding_variance[0..6], 3));
    @memset(&sliding_mean, 0);
    @memset(&sliding_stddev, 0);
    try std.testing.expectEqual(@as(usize, 7), B.slidingMeanStddevSliceAs(f64, &bytes, &sliding_mean, &sliding_stddev, 3));
    try std.testing.expectApproxEqAbs(@as(f64, 280.0 / 3.0), sliding_mean[0], 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 12288.888888888889)), sliding_stddev[0], 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 66.66666666666667)), sliding_stddev[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingMeanStddevSliceCheckedAs(f64, &bytes, &sliding_mean, &sliding_stddev, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMeanStddevSliceCheckedAs(f64, &bytes, sliding_mean[0..6], &sliding_stddev, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMeanStddevSliceCheckedAs(f64, &bytes, &sliding_mean, sliding_stddev[0..6], 3));
    try std.testing.expectEqual(@as(usize, 0), B.slidingMeanSliceAs(f64, &bytes, &sliding_mean, 0));
    try std.testing.expectEqual(@as(usize, 0), B.slidingVarianceSliceAs(f64, &bytes, &sliding_variance, bytes.len + 1));
    try std.testing.expectEqual(@as(usize, 0), B.slidingMeanVarianceSliceAs(f64, &bytes, &sliding_mean, &sliding_variance, 0));
    try std.testing.expectEqual(@as(usize, 0), B.slidingStddevSliceAs(f64, &bytes, &sliding_stddev, 0));
    try std.testing.expectEqual(@as(usize, 0), B.slidingMeanStddevSliceAs(f64, &bytes, &sliding_mean, &sliding_stddev, bytes.len + 1));
    var sliding_min = [_]u8{0} ** 7;
    var sliding_max = [_]u8{0} ** 7;
    var sliding_indexes = [_]usize{0} ** (bytes.len * 2);
    try std.testing.expectEqual(@as(usize, 7), B.slidingMinSlice(&bytes, &sliding_min, sliding_indexes[0..bytes.len], 3));
    try std.testing.expectEqual([7]u8{ 10, 10, 20, 30, 40, 50, 60 }, sliding_min);
    try std.testing.expectEqual(@as(usize, 7), B.slidingMaxSlice(&bytes, &sliding_max, sliding_indexes[0..bytes.len], 3));
    try std.testing.expectEqual([7]u8{ 250, 30, 40, 50, 60, 70, 80 }, sliding_max);
    try std.testing.expectEqual(@as(usize, 7), B.slidingMinMaxSlice(&bytes, &sliding_min, &sliding_max, &sliding_indexes, 3));
    try std.testing.expectEqual([7]u8{ 10, 10, 20, 30, 40, 50, 60 }, sliding_min);
    try std.testing.expectEqual([7]u8{ 250, 30, 40, 50, 60, 70, 80 }, sliding_max);
    try std.testing.expectEqual(@as(?usize, 7), B.slidingMinSliceChecked(&bytes, &sliding_min, sliding_indexes[0..bytes.len], 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMinSliceChecked(&bytes, sliding_min[0..6], sliding_indexes[0..bytes.len], 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMinSliceChecked(&bytes, &sliding_min, sliding_indexes[0 .. bytes.len - 1], 3));
    try std.testing.expectEqual(@as(?usize, 7), B.slidingMaxSliceChecked(&bytes, &sliding_max, sliding_indexes[0..bytes.len], 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMaxSliceChecked(&bytes, sliding_max[0..6], sliding_indexes[0..bytes.len], 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMaxSliceChecked(&bytes, &sliding_max, sliding_indexes[0 .. bytes.len - 1], 3));
    try std.testing.expectEqual(@as(?usize, 7), B.slidingMinMaxSliceChecked(&bytes, &sliding_min, &sliding_max, &sliding_indexes, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMinMaxSliceChecked(&bytes, sliding_min[0..6], &sliding_max, &sliding_indexes, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMinMaxSliceChecked(&bytes, &sliding_min, sliding_max[0..6], &sliding_indexes, 3));
    try std.testing.expectEqual(@as(?usize, null), B.slidingMinMaxSliceChecked(&bytes, &sliding_min, &sliding_max, sliding_indexes[0 .. bytes.len * 2 - 1], 3));
    try std.testing.expectEqual(@as(usize, 0), B.slidingMinSlice(&bytes, &sliding_min, sliding_indexes[0..bytes.len], 0));
    try std.testing.expectEqual(@as(usize, 0), B.slidingMaxSlice(&bytes, &sliding_max, sliding_indexes[0..bytes.len], bytes.len + 1));
    try std.testing.expectEqual(@as(usize, 0), B.slidingMinMaxSlice(&bytes, &sliding_min, &sliding_max, &sliding_indexes, 0));
    var scanned_and = [_]u8{0} ** bytes.len;
    try std.testing.expectEqual(@as(u8, 0), B.scanSlice(&bytes, &scanned_and, .And, 0xff));
    try std.testing.expectEqual([_]u8{ 250, 10, 0, 0, 0, 0, 0, 0, 0 }, scanned_and);
    try std.testing.expectEqual(@as(?u8, 0), B.scanSliceChecked(&bytes, &scanned_and, .And, 0xff));
    try std.testing.expectEqual(@as(?u8, null), B.scanSliceChecked(&bytes, scanned_and[0 .. bytes.len - 1], .And, 0xff));
    @memset(&scanned_and, 0);
    try std.testing.expectEqual(@as(u8, 0), B.scanSliceAnd(&bytes, &scanned_and, 0xff));
    try std.testing.expectEqual([_]u8{ 250, 10, 0, 0, 0, 0, 0, 0, 0 }, scanned_and);
    try std.testing.expectEqual(@as(?u8, 0), B.scanSliceAndChecked(&bytes, &scanned_and, 0xff));
    try std.testing.expectEqual(@as(?u8, null), B.scanSliceAndChecked(&bytes, scanned_and[0 .. bytes.len - 1], 0xff));
    var scanned_or = [_]u8{0} ** bytes.len;
    try std.testing.expectEqual(@as(u8, 254), B.scanSliceOr(&bytes, &scanned_or, 0));
    try std.testing.expectEqual([_]u8{ 250, 250, 254, 254, 254, 254, 254, 254, 254 }, scanned_or);
    try std.testing.expectEqual(@as(?u8, 254), B.scanSliceOrChecked(&bytes, &scanned_or, 0));
    try std.testing.expectEqual(@as(?u8, null), B.scanSliceOrChecked(&bytes, scanned_or[0 .. bytes.len - 1], 0));
    var scanned_xor = [_]u8{0} ** bytes.len;
    try std.testing.expectEqual(@as(u8, 202), B.scanSliceXor(&bytes, &scanned_xor, 0));
    try std.testing.expectEqual([_]u8{ 250, 240, 228, 250, 210, 224, 220, 154, 202 }, scanned_xor);
    try std.testing.expectEqual(@as(?u8, 202), B.scanSliceXorChecked(&bytes, &scanned_xor, 0));
    try std.testing.expectEqual(@as(?u8, null), B.scanSliceXorChecked(&bytes, scanned_xor[0 .. bytes.len - 1], 0));

    const floats = [_]f32{ 1.0e20, 1.0, -1.0e20, 3.0, 4.0 };
    const ones = [_]f32{ 1.0, 1.0, 1.0, 1.0, 1.0 };
    const FV = Fixed(f32, 128);
    try std.testing.expectApproxEqAbs(@as(f64, 8.0), FV.sumSliceCompensatedAs(&floats, f64), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 8.0), FV.dotSliceCompensatedAs(&floats, &ones, f64), 0.00001);
    const stats_input = [_]f32{ 1.0, 2.0, 3.0, 4.0 };
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), FV.meanSliceAs(&stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.25), FV.varianceSliceAs(&stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 1.25)), FV.stddevSliceAs(&stats_input, f64).?, 0.00001);
    const stats_summary = FV.summaryStatsSliceAs(&stats_input, f64).?;
    try std.testing.expectEqual(@as(usize, 4), stats_summary.count);
    try std.testing.expectEqual(@as(f32, 1.0), stats_summary.min);
    try std.testing.expectEqual(@as(f32, 4.0), stats_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), stats_summary.sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), stats_summary.mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.25), stats_summary.variance, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 1.25)), stats_summary.stddev, 0.00001);
    const row_stats_input = [_]f32{
        1.0,  2.0, 3.0,
        -1.0, 1.0, 5.0,
    };
    var row_stats = [_]FV.SummaryStats(f64){.{ .count = 0, .min = 0, .max = 0, .sum = 0, .mean = 0, .variance = 0, .stddev = 0 }} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.summaryStatsRowsSliceAs(&row_stats_input, 3, f64, &row_stats));
    try std.testing.expectEqual(@as(usize, 3), row_stats[0].count);
    try std.testing.expectEqual(@as(f32, 1.0), row_stats[0].min);
    try std.testing.expectEqual(@as(f32, 3.0), row_stats[0].max);
    try std.testing.expectApproxEqAbs(@as(f64, 6.0), row_stats[0].sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), row_stats[0].mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), row_stats[0].variance, 0.00001);
    try std.testing.expectEqual(@as(f32, -1.0), row_stats[1].min);
    try std.testing.expectEqual(@as(f32, 5.0), row_stats[1].max);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0), row_stats[1].sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 3.0), row_stats[1].mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 56.0 / 9.0), row_stats[1].variance, 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.summaryStatsRowsSliceCheckedAs(&row_stats_input, 3, f64, &row_stats));
    try std.testing.expectEqual(@as(?usize, null), FV.summaryStatsRowsSliceCheckedAs(&row_stats_input, 3, f64, row_stats[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.summaryStatsRowsSliceCheckedAs(row_stats_input[0..5], 3, f64, row_stats[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.summaryStatsRowsSliceCheckedAs(&row_stats_input, 0, f64, &row_stats));
    var row_means = [_]f64{0} ** 2;
    var row_variances = [_]f64{0} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.meanVarianceRowsSliceAs(&row_stats_input, 3, f64, &row_means, &row_variances));
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), row_means[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), row_variances[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 3.0), row_means[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 56.0 / 9.0), row_variances[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.meanVarianceRowsSliceCheckedAs(&row_stats_input, 3, f64, &row_means, &row_variances));
    try std.testing.expectEqual(@as(?usize, null), FV.meanVarianceRowsSliceCheckedAs(&row_stats_input, 3, f64, row_means[0..1], &row_variances));
    try std.testing.expectEqual(@as(?usize, null), FV.meanVarianceRowsSliceCheckedAs(&row_stats_input, 3, f64, &row_means, row_variances[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.meanVarianceRowsSliceCheckedAs(row_stats_input[0..5], 3, f64, row_means[0..1], row_variances[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.meanVarianceRowsSliceCheckedAs(&row_stats_input, 0, f64, &row_means, &row_variances));
    var row_stddevs = [_]f64{0} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.meanStddevRowsSliceAs(&row_stats_input, 3, f64, &row_means, &row_stddevs));
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), row_means[0], 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 2.0 / 3.0)), row_stddevs[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 3.0), row_means[1], 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 56.0 / 9.0)), row_stddevs[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.meanStddevRowsSliceCheckedAs(&row_stats_input, 3, f64, &row_means, &row_stddevs));
    try std.testing.expectEqual(@as(?usize, null), FV.meanStddevRowsSliceCheckedAs(&row_stats_input, 3, f64, row_means[0..1], &row_stddevs));
    try std.testing.expectEqual(@as(?usize, null), FV.meanStddevRowsSliceCheckedAs(&row_stats_input, 3, f64, &row_means, row_stddevs[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.meanStddevRowsSliceCheckedAs(row_stats_input[0..5], 3, f64, row_means[0..1], row_stddevs[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.meanStddevRowsSliceCheckedAs(&row_stats_input, 0, f64, &row_means, &row_stddevs));
    const stats_weights = [_]f32{ 1.0, 0.0, 3.0, 2.0 };
    const weighted_stats_summary = FV.weightedSummaryStatsSliceAs(&stats_input, &stats_weights, f64).?;
    try std.testing.expectEqual(@as(usize, 3), weighted_stats_summary.count);
    try std.testing.expectEqual(@as(f32, 1.0), weighted_stats_summary.min);
    try std.testing.expectEqual(@as(f32, 4.0), weighted_stats_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 6.0), weighted_stats_summary.weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 18.0), weighted_stats_summary.weighted_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), weighted_stats_summary.mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_stats_summary.variance, 0.00001);
    const row_weights = [_]f32{
        1.0, 0.0, 3.0,
        2.0, 1.0, 1.0,
    };
    var row_weighted_stats = [_]FV.WeightedSummaryStats(f64){.{ .count = 0, .weight_sum = 0, .min = 0, .max = 0, .weighted_sum = 0, .mean = 0, .variance = 0, .stddev = 0 }} ** 2;
    try std.testing.expectEqual(@as(?usize, 2), FV.weightedSummaryStatsRowsSliceAs(&row_stats_input, &row_weights, 3, f64, &row_weighted_stats));
    try std.testing.expectEqual(@as(usize, 2), row_weighted_stats[0].count);
    try std.testing.expectEqual(@as(f32, 1.0), row_weighted_stats[0].min);
    try std.testing.expectEqual(@as(f32, 3.0), row_weighted_stats[0].max);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), row_weighted_stats[0].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), row_weighted_stats[0].weighted_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), row_weighted_stats[0].mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), row_weighted_stats[0].variance, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), row_weighted_stats[1].count);
    try std.testing.expectEqual(@as(f32, -1.0), row_weighted_stats[1].min);
    try std.testing.expectEqual(@as(f32, 5.0), row_weighted_stats[1].max);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), row_weighted_stats[1].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), row_weighted_stats[1].weighted_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), row_weighted_stats[1].mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 6.0), row_weighted_stats[1].variance, 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.weightedSummaryStatsRowsSliceCheckedAs(&row_stats_input, &row_weights, 3, f64, &row_weighted_stats));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedSummaryStatsRowsSliceCheckedAs(&row_stats_input, &row_weights, 3, f64, row_weighted_stats[0..1]));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedSummaryStatsRowsSliceCheckedAs(&row_stats_input, row_weights[0..5], 3, f64, &row_weighted_stats));
    try std.testing.expectEqual(@as(?usize, 0), FV.weightedSummaryStatsRowsSliceCheckedAs(row_stats_input[0..5], row_weights[0..5], 3, f64, row_weighted_stats[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.weightedSummaryStatsRowsSliceCheckedAs(&row_stats_input, &row_weights, 0, f64, &row_weighted_stats));
    var row_weights_invalid = row_weights;
    row_weights_invalid[4] = -1.0;
    try std.testing.expectEqual(@as(?usize, null), FV.weightedSummaryStatsRowsSliceAs(&row_stats_input, &row_weights_invalid, 3, f64, &row_weighted_stats));
    var row_weights_zero = row_weights;
    row_weights_zero[3] = 0.0;
    row_weights_zero[4] = 0.0;
    row_weights_zero[5] = 0.0;
    try std.testing.expectEqual(@as(?usize, null), FV.weightedSummaryStatsRowsSliceAs(&row_stats_input, &row_weights_zero, 3, f64, &row_weighted_stats));
    const weighted_non_negative_summary = FV.weightedSummaryStatsSliceWhereAs(&stats_input, &stats_weights, nonNegativeF32, f64).?;
    try std.testing.expectEqual(@as(usize, 3), weighted_non_negative_summary.count);
    try std.testing.expectEqual(@as(f32, 1.0), weighted_non_negative_summary.min);
    try std.testing.expectEqual(@as(f32, 4.0), weighted_non_negative_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 6.0), weighted_non_negative_summary.weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 18.0), weighted_non_negative_summary.weighted_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), weighted_non_negative_summary.mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_non_negative_summary.variance, 0.00001);
    const byte_summary = B.summaryStatsSliceAs(&bytes, f64).?;
    try std.testing.expectEqual(bytes.len, byte_summary.count);
    try std.testing.expectEqual(@as(u8, 10), byte_summary.min);
    try std.testing.expectEqual(@as(u8, 250), byte_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 610.0), byte_summary.sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 610.0 / 9.0), byte_summary.mean, 0.00001);
    const byte_summary_weights = [_]u8{ 0, 1, 1, 0, 2, 0, 0, 1, 0 };
    const weighted_byte_summary = B.weightedSummaryStatsSliceAs(&bytes, &byte_summary_weights, f64).?;
    try std.testing.expectEqual(@as(usize, 4), weighted_byte_summary.count);
    try std.testing.expectEqual(@as(u8, 10), weighted_byte_summary.min);
    try std.testing.expectEqual(@as(u8, 70), weighted_byte_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0), weighted_byte_summary.weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 180.0), weighted_byte_summary.weighted_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 36.0), weighted_byte_summary.mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 424.0), weighted_byte_summary.variance, 0.00001);
    const small_byte_summary = B.summaryStatsSliceWhereAs(&bytes, lessThan100U8, f64).?;
    try std.testing.expectEqual(@as(usize, 8), small_byte_summary.count);
    try std.testing.expectEqual(@as(u8, 10), small_byte_summary.min);
    try std.testing.expectEqual(@as(u8, 80), small_byte_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 360.0), small_byte_summary.sum, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.meanSliceAs(&[_]f32{}, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.varianceSliceAs(&[_]f32{}, f64));
    try std.testing.expectEqual(@as(?FV.SummaryStats(f64), null), FV.summaryStatsSliceAs(&[_]f32{}, f64));
    try std.testing.expectEqual(@as(?FV.SummaryStats(f64), null), FV.summaryStatsSliceWhereAs(&[_]f32{ -1.0, -2.0 }, positiveF32, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceAs(&[_]f32{}, &stats_weights, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceAs(&stats_input, &[_]f32{ 0.0, 0.0, 0.0, 0.0 }, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceAs(&stats_input, &[_]f32{ 1.0, -1.0, 1.0, 1.0 }, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceAs(&stats_input, &[_]f32{ 1.0, 1.0 }, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceWhereAs(&[_]f32{}, &stats_weights, nonNegativeF32, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceWhereAs(&[_]f32{ -1.0, -2.0 }, &[_]f32{ 1.0, 1.0 }, positiveF32, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceWhereAs(&stats_input, &[_]f32{ 0.0, 0.0, 0.0, 0.0 }, nonNegativeF32, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceWhereAs(&stats_input, &[_]f32{ 1.0, -1.0, 1.0, 1.0 }, nonNegativeF32, f64));
    try std.testing.expectEqual(@as(?FV.WeightedSummaryStats(f64), null), FV.weightedSummaryStatsSliceWhereAs(&stats_input, &[_]f32{ 1.0, 1.0 }, nonNegativeF32, f64));
    const stats_double = [_]f32{ 2.0, 4.0, 6.0, 8.0 };
    const stats_inverse = [_]f32{ 8.0, 6.0, 4.0, 2.0 };
    const predicted = [_]f32{ 1.0, 3.0, 2.0, 5.0 };
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), FV.squaredDistanceSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 3.0)), FV.euclideanDistanceSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), FV.manhattanDistanceSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    const mixed_distance = [_]f32{ 1.0, -2.0, 3.0, 4.0 };
    const mixed_predicted = [_]f32{ 2.0, 1.0, 1.0, 10.0 };
    const positive_summary = FV.summaryStatsSliceWhereAs(&mixed_distance, positiveF32, f64).?;
    try std.testing.expectEqual(@as(usize, 3), positive_summary.count);
    try std.testing.expectEqual(@as(f32, 1.0), positive_summary.min);
    try std.testing.expectEqual(@as(f32, 4.0), positive_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 8.0), positive_summary.sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 8.0 / 3.0), positive_summary.mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 14.0 / 9.0), positive_summary.variance, 0.00001);
    const mixed_weights = [_]f32{ 1.0, -9.0, 0.0, 2.0 };
    const weighted_positive_summary = FV.weightedSummaryStatsSliceWhereAs(&mixed_distance, &mixed_weights, positiveF32, f64).?;
    try std.testing.expectEqual(@as(usize, 2), weighted_positive_summary.count);
    try std.testing.expectEqual(@as(f32, 1.0), weighted_positive_summary.min);
    try std.testing.expectEqual(@as(f32, 4.0), weighted_positive_summary.max);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), weighted_positive_summary.weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 9.0), weighted_positive_summary.weighted_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0), weighted_positive_summary.mean, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), weighted_positive_summary.variance, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 41.0), FV.squaredDistanceSliceWhereAs(&mixed_distance, &mixed_predicted, firstPositiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 41.0)), FV.euclideanDistanceSliceWhereAs(&mixed_distance, &mixed_predicted, firstPositiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 9.0), FV.manhattanDistanceSliceWhereAs(&mixed_distance, &mixed_predicted, firstPositiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 30.0), FV.squaredNormSliceAs(&stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 26.0), FV.squaredNormSliceWhereAs(&mixed_distance, positiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), FV.normL1SliceAs(&stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 30.0)), FV.normL2SliceAs(&stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 26.0)), FV.normL2SliceWhereAs(&mixed_distance, positiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.cosineSimilaritySliceAs(&stats_input, &stats_double, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), FV.cosineDistanceSliceAs(&stats_input, &stats_double, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), FV.cosineSimilaritySliceAs(&stats_input, &stats_inverse, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 3.0), FV.cosineDistanceSliceAs(&stats_input, &stats_inverse, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 45.0 / @sqrt(@as(f64, 2730.0))), FV.cosineSimilaritySliceWhereAs(&mixed_distance, &mixed_predicted, firstPositiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 - 45.0 / @sqrt(@as(f64, 2730.0))), FV.cosineDistanceSliceWhereAs(&mixed_distance, &mixed_predicted, firstPositiveF32, f64).?, 0.00001);
    var l2_normalized = [_]f32{0} ** stats_input.len;
    try std.testing.expectEqual(stats_input.len, FV.normalizeL2SliceAs(&stats_input, &l2_normalized, f64, 0.0));
    try std.testing.expectApproxEqAbs(@as(f32, @floatCast(1.0 / @sqrt(@as(f64, 30.0)))), l2_normalized[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, @floatCast(4.0 / @sqrt(@as(f64, 30.0)))), l2_normalized[3], 0.00001);
    try std.testing.expectEqual(@as(?usize, stats_input.len), FV.normalizeL2SliceCheckedAs(&stats_input, &l2_normalized, f64, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.normalizeL2SliceCheckedAs(&stats_input, l2_normalized[0 .. stats_input.len - 1], f64, 0.0));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeL2SliceCheckedAs(&[_]f32{}, l2_normalized[0..0], f64, 0.0));
    var zero_normalized = [_]f32{0} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.normalizeL2SliceAs(&[_]f32{ 0.0, 0.0 }, &zero_normalized, f64, 0.5));
    try std.testing.expectEqual([_]f32{ 0.5, 0.5 }, zero_normalized);
    try std.testing.expectEqual(@as(?usize, 2), FV.normalizeL2SliceCheckedAs(&[_]f32{ 0.0, 0.0 }, &zero_normalized, f64, 0.5));
    const row_norm_input = [_]f32{
        3.0, 4.0,
        0.0, 0.0,
        1.0, 2.0,
    };
    var row_norm_output = [_]f32{0} ** row_norm_input.len;
    try std.testing.expectEqual(row_norm_input.len, FV.normalizeL2RowsSliceAs(&row_norm_input, 2, &row_norm_output, f64, 0.5));
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), row_norm_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), row_norm_output[1], 0.00001);
    try std.testing.expectEqual(@as(f32, 0.5), row_norm_output[2]);
    try std.testing.expectEqual(@as(f32, 0.5), row_norm_output[3]);
    try std.testing.expectApproxEqAbs(@as(f32, @floatCast(1.0 / @sqrt(@as(f64, 5.0)))), row_norm_output[4], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, @floatCast(2.0 / @sqrt(@as(f64, 5.0)))), row_norm_output[5], 0.00001);
    try std.testing.expectEqual(@as(?usize, row_norm_input.len), FV.normalizeL2RowsSliceCheckedAs(&row_norm_input, 2, &row_norm_output, f64, 0.5));
    try std.testing.expectEqual(@as(?usize, null), FV.normalizeL2RowsSliceCheckedAs(&row_norm_input, 2, row_norm_output[0..5], f64, 0.5));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeL2RowsSliceCheckedAs(row_norm_input[0..5], 2, row_norm_output[0..5], f64, 0.5));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeL2RowsSliceCheckedAs(&row_norm_input, 0, &row_norm_output, f64, 0.5));
    const l2_query = [_]f32{ 3.0, 4.0 };
    const l2_candidates = [_]f32{
        0.0,  0.0,
        6.0,  8.0,
        3.0,  5.0,
        -3.0, -4.0,
    };
    var l2_scores = [_]f64{0} ** 4;
    try std.testing.expectEqual(@as(usize, 4), FV.scoreSquaredDistanceRowsSliceAs(&l2_query, &l2_candidates, 2, f64, &l2_scores));
    try std.testing.expectApproxEqAbs(@as(f64, 25.0), l2_scores[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 25.0), l2_scores[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), l2_scores[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), l2_scores[3], 0.00001);
    try std.testing.expectEqual(@as(?usize, 4), FV.scoreSquaredDistanceRowsSliceCheckedAs(&l2_query, &l2_candidates, 2, f64, &l2_scores));
    try std.testing.expectEqual(@as(?usize, null), FV.scoreSquaredDistanceRowsSliceCheckedAs(&l2_query, &l2_candidates, 2, f64, l2_scores[0..3]));
    try std.testing.expectEqual(@as(?usize, 0), FV.scoreSquaredDistanceRowsSliceCheckedAs(&l2_query, &l2_candidates, 0, f64, l2_scores[0..0]));
    const l2_queries = [_]f32{
        3.0,  4.0,
        -3.0, -4.0,
    };
    var l2_score_matrix = [_]f64{0} ** 8;
    try std.testing.expectEqual(@as(usize, 8), FV.scoreSquaredDistanceMatrixSliceAs(&l2_queries, &l2_candidates, 2, f64, &l2_score_matrix));
    try std.testing.expectEqual([_]f64{ 25.0, 25.0, 1.0, 100.0, 25.0, 225.0, 117.0, 0.0 }, l2_score_matrix);
    try std.testing.expectEqual(@as(?usize, 8), FV.scoreSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, &l2_score_matrix));
    try std.testing.expectEqual(@as(?usize, null), FV.scoreSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, l2_score_matrix[0..7]));
    try std.testing.expectEqual(@as(?usize, 0), FV.scoreSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 0, f64, l2_score_matrix[0..0]));
    var l2_batch_nearest = [_]FV.NearestNeighbor(f64){.{ .index = 0, .score = 0 }} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.nearestSquaredDistanceMatrixSliceAs(&l2_queries, &l2_candidates, 2, f64, &l2_batch_nearest));
    try std.testing.expectEqual(@as(usize, 2), l2_batch_nearest[0].index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), l2_batch_nearest[0].score, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), l2_batch_nearest[1].index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), l2_batch_nearest[1].score, 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.nearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, &l2_batch_nearest));
    try std.testing.expectEqual(@as(?usize, null), FV.nearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, l2_batch_nearest[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.nearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 0, f64, l2_batch_nearest[0..0]));
    var l2_batch_topk = [_]FV.NearestNeighbor(f64){.{ .index = 0, .score = 0 }} ** 4;
    var l2_batch_counts = [_]usize{0} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.topKNearestSquaredDistanceMatrixSliceAs(&l2_queries, &l2_candidates, 2, f64, 2, &l2_batch_topk, &l2_batch_counts));
    try std.testing.expectEqual([_]usize{ 2, 2 }, l2_batch_counts);
    try std.testing.expectEqual(@as(usize, 2), l2_batch_topk[0].index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), l2_batch_topk[0].score, 0.00001);
    try std.testing.expectEqual(@as(usize, 0), l2_batch_topk[1].index);
    try std.testing.expectEqual(@as(usize, 3), l2_batch_topk[2].index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), l2_batch_topk[2].score, 0.00001);
    try std.testing.expectEqual(@as(usize, 0), l2_batch_topk[3].index);
    try std.testing.expectEqual(@as(?usize, 2), FV.topKNearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, 2, &l2_batch_topk, &l2_batch_counts));
    try std.testing.expectEqual(@as(?usize, null), FV.topKNearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, 2, l2_batch_topk[0..3], &l2_batch_counts));
    try std.testing.expectEqual(@as(?usize, null), FV.topKNearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, 2, &l2_batch_topk, l2_batch_counts[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.topKNearestSquaredDistanceMatrixSliceCheckedAs(&l2_queries, &l2_candidates, 2, f64, 0, l2_batch_topk[0..0], l2_batch_counts[0..0]));
    const nearest_l2 = FV.nearestSquaredDistanceSliceAs(&l2_query, &l2_candidates, 2, f64).?;
    try std.testing.expectEqual(@as(usize, 2), nearest_l2.index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), nearest_l2.score, 0.00001);
    var top_l2 = [_]FV.NearestNeighbor(f64){.{ .index = 0, .score = 0 }} ** 3;
    const top_l2_count = FV.topKNearestSquaredDistanceSliceAs(&l2_query, &l2_candidates, 2, f64, &top_l2);
    try std.testing.expectEqual(@as(usize, 3), top_l2_count);
    try std.testing.expectEqual(@as(usize, 2), top_l2[0].index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), top_l2[0].score, 0.00001);
    try std.testing.expectEqual(@as(usize, 0), top_l2[1].index);
    try std.testing.expectApproxEqAbs(@as(f64, 25.0), top_l2[1].score, 0.00001);
    try std.testing.expectEqual(@as(usize, 1), top_l2[2].index);
    try std.testing.expectApproxEqAbs(@as(f64, 25.0), top_l2[2].score, 0.00001);
    const cosine_candidates = [_]f32{
        8.0, 6.0, 4.0, 2.0,
        2.0, 4.0, 6.0, 8.0,
        0.0, 0.0, 0.0, 0.0,
        1.0, 3.0, 2.0, 5.0,
    };
    var cosine_scores = [_]f64{0} ** 4;
    try std.testing.expectEqual(@as(usize, 4), FV.scoreCosineSimilarityRowsSliceAs(&stats_input, &cosine_candidates, stats_input.len, f64, &cosine_scores, -2.0));
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), cosine_scores[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), cosine_scores[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, -2.0), cosine_scores[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 33.0 / @sqrt(@as(f64, 1170.0))), cosine_scores[3], 0.00001);
    try std.testing.expectEqual(@as(?usize, 4), FV.scoreCosineSimilarityRowsSliceCheckedAs(&stats_input, &cosine_candidates, stats_input.len, f64, &cosine_scores, -2.0));
    try std.testing.expectEqual(@as(?usize, null), FV.scoreCosineSimilarityRowsSliceCheckedAs(&stats_input, &cosine_candidates, stats_input.len, f64, cosine_scores[0..3], -2.0));
    try std.testing.expectEqual(@as(?usize, 0), FV.scoreCosineSimilarityRowsSliceCheckedAs(&stats_input, &cosine_candidates, 0, f64, cosine_scores[0..0], -2.0));
    const cosine_queries = [_]f32{
        1.0, 2.0, 3.0, 4.0,
        8.0, 6.0, 4.0, 2.0,
    };
    var cosine_score_matrix = [_]f64{0} ** 8;
    try std.testing.expectEqual(@as(usize, 8), FV.scoreCosineSimilarityMatrixSliceAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, &cosine_score_matrix, -2.0));
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), cosine_score_matrix[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), cosine_score_matrix[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, -2.0), cosine_score_matrix[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), cosine_score_matrix[4], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), cosine_score_matrix[5], 0.00001);
    try std.testing.expectEqual(@as(?usize, 8), FV.scoreCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, &cosine_score_matrix, -2.0));
    try std.testing.expectEqual(@as(?usize, null), FV.scoreCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, cosine_score_matrix[0..7], -2.0));
    try std.testing.expectEqual(@as(?usize, 0), FV.scoreCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, 0, f64, cosine_score_matrix[0..0], -2.0));
    var cosine_batch_nearest = [_]?FV.NearestNeighbor(f64){null} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.nearestCosineSimilarityMatrixSliceAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, &cosine_batch_nearest));
    try std.testing.expect(cosine_batch_nearest[0] != null);
    try std.testing.expectEqual(@as(usize, 1), cosine_batch_nearest[0].?.index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), cosine_batch_nearest[0].?.score, 0.00001);
    try std.testing.expect(cosine_batch_nearest[1] != null);
    try std.testing.expectEqual(@as(usize, 0), cosine_batch_nearest[1].?.index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), cosine_batch_nearest[1].?.score, 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.nearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, &cosine_batch_nearest));
    try std.testing.expectEqual(@as(?usize, null), FV.nearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, cosine_batch_nearest[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.nearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, 0, f64, cosine_batch_nearest[0..0]));
    var cosine_batch_topk = [_]FV.NearestNeighbor(f64){.{ .index = 0, .score = 0 }} ** 4;
    var cosine_batch_counts = [_]usize{0} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.topKNearestCosineSimilarityMatrixSliceAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, 2, &cosine_batch_topk, &cosine_batch_counts));
    try std.testing.expectEqual([_]usize{ 2, 2 }, cosine_batch_counts);
    try std.testing.expectEqual(@as(usize, 1), cosine_batch_topk[0].index);
    try std.testing.expectEqual(@as(usize, 3), cosine_batch_topk[1].index);
    try std.testing.expectEqual(@as(usize, 0), cosine_batch_topk[2].index);
    try std.testing.expectEqual(@as(usize, 1), cosine_batch_topk[3].index);
    try std.testing.expectEqual(@as(?usize, 2), FV.topKNearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, 2, &cosine_batch_topk, &cosine_batch_counts));
    try std.testing.expectEqual(@as(?usize, null), FV.topKNearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, 2, cosine_batch_topk[0..3], &cosine_batch_counts));
    try std.testing.expectEqual(@as(?usize, null), FV.topKNearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, 2, &cosine_batch_topk, cosine_batch_counts[0..1]));
    try std.testing.expectEqual(@as(?usize, 0), FV.topKNearestCosineSimilarityMatrixSliceCheckedAs(&cosine_queries, &cosine_candidates, stats_input.len, f64, 0, cosine_batch_topk[0..0], cosine_batch_counts[0..0]));
    const nearest_cosine = FV.nearestCosineSimilaritySliceAs(&stats_input, &cosine_candidates, stats_input.len, f64).?;
    try std.testing.expectEqual(@as(usize, 1), nearest_cosine.index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), nearest_cosine.score, 0.00001);
    var top_cosine = [_]FV.NearestNeighbor(f64){.{ .index = 0, .score = 0 }} ** 2;
    const top_cosine_count = FV.topKNearestCosineSimilaritySliceAs(&stats_input, &cosine_candidates, stats_input.len, f64, &top_cosine);
    try std.testing.expectEqual(@as(usize, 2), top_cosine_count);
    try std.testing.expectEqual(@as(usize, 1), top_cosine[0].index);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), top_cosine[0].score, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), top_cosine[1].index);
    try std.testing.expectEqual(@as(?FV.NearestNeighbor(f64), null), FV.nearestSquaredDistanceSliceAs(&l2_query, l2_candidates[0 .. l2_candidates.len - 1], 2, f64));
    try std.testing.expectEqual(@as(?FV.NearestNeighbor(f64), null), FV.nearestCosineSimilaritySliceAs(&[_]f32{ 0.0, 0.0 }, &l2_candidates, 2, f64));
    try std.testing.expectEqual(@as(?FV.NearestNeighbor(f64), null), FV.nearestCosineSimilaritySliceAs(&l2_query, &[_]f32{ 0.0, 0.0, 0.0, 0.0 }, 2, f64));
    try std.testing.expectEqual(@as(usize, 0), FV.topKNearestSquaredDistanceSliceAs(&l2_query, &l2_candidates, 2, f64, &[_]FV.NearestNeighbor(f64){}));
    try std.testing.expectEqual(@as(usize, 0), FV.topKNearestCosineSimilaritySliceAs(&l2_query, &[_]f32{ 0.0, 0.0, 0.0, 0.0 }, 2, f64, &top_cosine));
    try std.testing.expectEqual(@as(usize, 0), FV.scoreSquaredDistanceRowsSliceAs(&l2_query, l2_candidates[0 .. l2_candidates.len - 1], 2, f64, &l2_scores));
    try std.testing.expectEqual(@as(usize, 4), FV.scoreCosineSimilarityRowsSliceAs(&[_]f32{ 0.0, 0.0 }, &l2_candidates, 2, f64, &cosine_scores, -3.0));
    try std.testing.expectEqual([_]f64{ -3.0, -3.0, -3.0, -3.0 }, cosine_scores);
    try std.testing.expectEqual(@as(usize, 0), FV.scoreSquaredDistanceMatrixSliceAs(&l2_queries, l2_candidates[0 .. l2_candidates.len - 1], 2, f64, &l2_score_matrix));
    try std.testing.expectEqual(@as(usize, 0), FV.scoreCosineSimilarityMatrixSliceAs(&cosine_queries, &cosine_candidates, 0, f64, &cosine_score_matrix, -2.0));
    const mixed_cosine_queries = [_]f32{
        0.0, 0.0,
        3.0, 4.0,
    };
    try std.testing.expectEqual(@as(usize, 2), FV.nearestCosineSimilarityMatrixSliceAs(&mixed_cosine_queries, &l2_candidates, 2, f64, &cosine_batch_nearest));
    try std.testing.expectEqual(@as(?FV.NearestNeighbor(f64), null), cosine_batch_nearest[0]);
    try std.testing.expect(cosine_batch_nearest[1] != null);
    try std.testing.expectEqual(@as(usize, 1), cosine_batch_nearest[1].?.index);
    try std.testing.expectEqual(@as(usize, 2), FV.topKNearestCosineSimilarityMatrixSliceAs(&mixed_cosine_queries, &l2_candidates, 2, f64, 2, &cosine_batch_topk, &cosine_batch_counts));
    try std.testing.expectEqual([_]usize{ 0, 2 }, cosine_batch_counts);
    try std.testing.expectEqual(@as(usize, 1), cosine_batch_topk[2].index);
    try std.testing.expectEqual(@as(usize, 2), cosine_batch_topk[3].index);
    try std.testing.expectEqual(@as(usize, 0), FV.nearestSquaredDistanceMatrixSliceAs(&l2_queries, l2_candidates[0 .. l2_candidates.len - 1], 2, f64, &l2_batch_nearest));
    try std.testing.expectEqual(@as(usize, 0), FV.topKNearestSquaredDistanceMatrixSliceAs(&l2_queries, &l2_candidates, 2, f64, 0, &l2_batch_topk, &l2_batch_counts));
    try std.testing.expectEqual(@as(?f64, null), FV.squaredDistanceSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.squaredNormSliceAs(&[_]f32{}, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.squaredNormSliceWhereAs(&[_]f32{}, positiveF32, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), FV.squaredNormSliceWhereAs(&[_]f32{ -1.0, -2.0 }, positiveF32, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), FV.normL2SliceWhereAs(&[_]f32{ -1.0, -2.0 }, positiveF32, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.squaredDistanceSliceWhereAs(&[_]f32{}, &predicted, firstPositiveF32, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.manhattanDistanceSliceWhereAs(&stats_input, &[_]f32{ 1.0, 2.0 }, firstPositiveF32, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.normL1SliceAs(&[_]f32{}, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.euclideanDistanceSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.euclideanDistanceSliceWhereAs(&stats_input, &[_]f32{ 1.0, 2.0 }, firstPositiveF32, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.cosineSimilaritySliceAs(&[_]f32{ 0.0, 0.0 }, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.cosineSimilaritySliceWhereAs(&[_]f32{}, &predicted, firstPositiveF32, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.cosineSimilaritySliceWhereAs(&stats_input, &[_]f32{ 1.0, 2.0 }, firstPositiveF32, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.cosineDistanceSliceWhereAs(&[_]f32{ -1.0, -2.0 }, &[_]f32{ 1.0, 2.0 }, firstPositiveF32, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.cosineDistanceSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), FV.covarianceSliceAs(&stats_input, &stats_double, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.correlationSliceAs(&stats_input, &stats_double, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, -1.0), FV.correlationSliceAs(&stats_input, &stats_inverse, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.covarianceSliceAs(&[_]f32{}, &stats_double, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.correlationSliceAs(&[_]f32{ 7.0, 7.0, 7.0, 7.0 }, &stats_double, f64));
    var sliding_covariance = [_]f64{0} ** 2;
    var sliding_correlation = [_]f64{0} ** 2;
    try std.testing.expectEqual(@as(usize, 2), FV.slidingCovarianceSliceAs(f64, &stats_input, &stats_double, &sliding_covariance, 3));
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 3.0), sliding_covariance[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 3.0), sliding_covariance[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.slidingCovarianceSliceCheckedAs(f64, &stats_input, &stats_double, &sliding_covariance, 3));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCovarianceSliceCheckedAs(f64, &stats_input, &[_]f32{ 1.0, 2.0 }, &sliding_covariance, 3));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCovarianceSliceCheckedAs(f64, &stats_input, &stats_double, sliding_covariance[0..1], 3));
    try std.testing.expectEqual(@as(usize, 2), FV.slidingCorrelationSliceAs(f64, &stats_input, &stats_double, &sliding_correlation, 3, 0.0));
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), sliding_correlation[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), sliding_correlation[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.slidingCorrelationSliceCheckedAs(f64, &stats_input, &stats_double, &sliding_correlation, 3, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCorrelationSliceCheckedAs(f64, &stats_input, &[_]f32{ 1.0, 2.0 }, &sliding_correlation, 3, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCorrelationSliceCheckedAs(f64, &stats_input, &stats_double, sliding_correlation[0..1], 3, 0.0));
    try std.testing.expectEqual(@as(usize, 2), FV.slidingCovarianceCorrelationSliceAs(f64, &stats_input, &stats_inverse, &sliding_covariance, &sliding_correlation, 3, 0.0));
    try std.testing.expectApproxEqAbs(@as(f64, -4.0 / 3.0), sliding_covariance[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, -1.0), sliding_correlation[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, -1.0), sliding_correlation[1], 0.00001);
    try std.testing.expectEqual(@as(?usize, 2), FV.slidingCovarianceCorrelationSliceCheckedAs(f64, &stats_input, &stats_inverse, &sliding_covariance, &sliding_correlation, 3, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCovarianceCorrelationSliceCheckedAs(f64, &stats_input, &[_]f32{ 1.0, 2.0 }, &sliding_covariance, &sliding_correlation, 3, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCovarianceCorrelationSliceCheckedAs(f64, &stats_input, &stats_inverse, sliding_covariance[0..1], &sliding_correlation, 3, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.slidingCovarianceCorrelationSliceCheckedAs(f64, &stats_input, &stats_inverse, &sliding_covariance, sliding_correlation[0..1], 3, 0.0));
    try std.testing.expectEqual(@as(usize, 0), FV.slidingCovarianceSliceAs(f64, &stats_input, &[_]f32{ 1.0, 2.0 }, &sliding_covariance, 3));
    const constant_for_corr = [_]f32{ 2.0, 2.0, 2.0, 2.0 };
    try std.testing.expectEqual(@as(usize, 2), FV.slidingCorrelationSliceAs(f64, &constant_for_corr, &stats_double, &sliding_correlation, 3, 0.5));
    try std.testing.expectEqual([_]f64{ 0.5, 0.5 }, sliding_correlation);
    try std.testing.expectEqual(@as(?usize, 0), FV.slidingCorrelationSliceCheckedAs(f64, &stats_input, &stats_double, sliding_correlation[0..0], 0, 0.0));
    const regression = FV.linearRegressionSliceAs(&stats_input, &stats_double, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), regression.slope, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), regression.intercept, 0.00001);
    try std.testing.expectEqual(@as(?FV.LinearRegression(f64), null), FV.linearRegressionSliceAs(&[_]f32{}, &stats_double, f64));
    try std.testing.expectEqual(@as(?FV.LinearRegression(f64), null), FV.linearRegressionSliceAs(&[_]f32{ 7.0, 7.0, 7.0, 7.0 }, &stats_double, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), FV.meanAbsoluteErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), FV.meanBiasErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), FV.meanBiasErrorSliceAs(&stats_input, &stats_double, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), FV.meanSquaredErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 48.0), FV.meanAbsolutePercentageErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 23.0 / 90.0), FV.symmetricMeanAbsolutePercentageErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 0.75)), FV.rootMeanSquaredErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.maxAbsoluteErrorSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    var median_abs_error_scratch = [_]f64{0} ** stats_input.len;
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.medianAbsoluteErrorSliceAs(&stats_input, &predicted, f64, &median_abs_error_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.medianAbsoluteErrorSliceAs(&[_]f32{ 0.0, 10.0, 20.0 }, &[_]f32{ 0.0, 11.0, 40.0 }, f64, &median_abs_error_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), FV.medianAbsoluteErrorSliceAs(&[_]f32{ 0.0, 10.0, 20.0, 30.0 }, &[_]f32{ 0.0, 11.0, 22.0, 60.0 }, f64, &median_abs_error_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.375), FV.huberLossSliceAs(&stats_input, &predicted, f64, 1.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.8125), FV.huberLossSliceAs(&[_]f32{ 0.0, 0.0 }, &[_]f32{ 0.5, 2.0 }, f64, 1.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.375), FV.quantileLossSliceAs(&stats_input, &predicted, f64, 0.5).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.85), FV.quantileLossSliceAs(&[_]f32{ 1.0, 3.0 }, &[_]f32{ 2.0, 1.0 }, f64, 0.7).?, 0.00001);
    const error_metrics = FV.errorMetricsSliceAs(&stats_input, &predicted, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), error_metrics.mean_absolute_error, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), error_metrics.mean_squared_error, 0.00001);
    try std.testing.expectApproxEqAbs(@sqrt(@as(f64, 0.75)), error_metrics.root_mean_squared_error, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), error_metrics.max_absolute_error, 0.00001);
    try std.testing.expect(error_metrics.r2_score != null);
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), error_metrics.r2_score.?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.meanAbsoluteErrorSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.meanBiasErrorSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.meanBiasErrorSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.meanSquaredErrorSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.meanAbsolutePercentageErrorSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.meanAbsolutePercentageErrorSliceAs(&[_]f32{0.0}, &[_]f32{1.0}, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.meanAbsolutePercentageErrorSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.symmetricMeanAbsolutePercentageErrorSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.symmetricMeanAbsolutePercentageErrorSliceAs(&[_]f32{0.0}, &[_]f32{0.0}, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.symmetricMeanAbsolutePercentageErrorSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.maxAbsoluteErrorSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.medianAbsoluteErrorSliceAs(&[_]f32{}, &predicted, f64, &median_abs_error_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.medianAbsoluteErrorSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64, &median_abs_error_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.medianAbsoluteErrorSliceAs(&stats_input, &predicted, f64, median_abs_error_scratch[0..3]));
    try std.testing.expectEqual(@as(?f64, null), FV.huberLossSliceAs(&[_]f32{}, &predicted, f64, 1.0));
    try std.testing.expectEqual(@as(?f64, null), FV.huberLossSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64, 1.0));
    try std.testing.expectEqual(@as(?f64, null), FV.huberLossSliceAs(&stats_input, &predicted, f64, 0.0));
    try std.testing.expectEqual(@as(?f64, null), FV.quantileLossSliceAs(&[_]f32{}, &predicted, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.quantileLossSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.quantileLossSliceAs(&stats_input, &predicted, f64, -0.1));
    try std.testing.expectEqual(@as(?f64, null), FV.quantileLossSliceAs(&stats_input, &predicted, f64, 1.1));
    try std.testing.expectEqual(@as(?FV.ErrorMetrics(f64), null), FV.errorMetricsSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?FV.ErrorMetrics(f64), null), FV.errorMetricsSliceAs(&stats_input, &[_]f32{ 1.0, 2.0 }, f64));
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), FV.r2ScoreSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.45), FV.explainedVarianceScoreSliceAs(&stats_input, &predicted, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.r2ScoreSliceAs(&stats_input, &stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.explainedVarianceScoreSliceAs(&stats_input, &stats_input, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.explainedVarianceScoreSliceAs(&stats_input, &[_]f32{ 2.0, 3.0, 4.0, 5.0 }, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.r2ScoreSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.explainedVarianceScoreSliceAs(&[_]f32{}, &predicted, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.r2ScoreSliceAs(&[_]f32{ 2.0, 2.0, 2.0 }, &[_]f32{ 2.0, 2.0, 2.0 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.explainedVarianceScoreSliceAs(&[_]f32{ 2.0, 2.0, 2.0 }, &[_]f32{ 2.0, 2.0, 2.0 }, f64));
    const constant_error_metrics = FV.errorMetricsSliceAs(&[_]f32{ 2.0, 2.0, 2.0 }, &[_]f32{ 2.0, 3.0, 2.0 }, f64).?;
    try std.testing.expectEqual(@as(?f64, null), constant_error_metrics.r2_score);

    const expected_labels = [_]u8{ 1, 0, 1, 0, 1, 0, 0, 1, 1 };
    const predicted_labels = [_]u8{ 1, 1, 0, 0, 1, 0, 1, 1, 0 };
    const label_metrics = B.binaryClassificationMetricsSliceAs(&expected_labels, &predicted_labels, 1, f64).?;
    const label_weights = [_]f64{ 1.0, 2.0, 1.0, 0.5, 1.5, 0.5, 2.0, 1.0, 1.0 };
    const negative_label_weights = [_]f64{ 1.0, 2.0, -1.0, 0.5, 1.5, 0.5, 2.0, 1.0, 1.0 };
    const weighted_label_counts = B.weightedBinaryClassificationCountsSliceAs(&expected_labels, &predicted_labels, 1, f64, &label_weights).?;
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), weighted_label_counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_label_counts.false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_label_counts.true_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), weighted_label_counts.false_negative, 0.00001);
    const weighted_label_metrics = B.weightedBinaryClassificationMetricsSliceAs(&expected_labels, &predicted_labels, 1, f64, &label_weights).?;
    try std.testing.expectApproxEqAbs(@as(f64, 4.5 / 10.5), weighted_label_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 7.5), weighted_label_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 5.5), weighted_label_metrics.recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 5.0), weighted_label_metrics.specificity.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), B.countSliceEq(&expected_labels, 1));
    const wide_labels = [_]u32{
        17, 1,  2,  17, 4,  5,  17, 7,
        8,  17, 10, 11, 17, 13, 14, 17,
        16, 17, 18, 19, 17, 21, 22, 23,
        17, 25, 26, 17, 28, 29, 30, 31,
        17, 33, 34, 35, 17,
    };
    const W = Fixed(u32, 1024);
    try std.testing.expectEqual(@as(usize, 12), W.countSliceEq(&wide_labels, 17));
    try std.testing.expectEqual(@as(usize, wide_labels.len - 12), W.countSliceNe(&wide_labels, 17));
    const signed_wide_labels = [_]i32{
        -17, 1,   2,  -17, 4,   5,  -17, 7,
        8,   -17, 10, 11,  -17, 13, 14,  -17,
        16,  -17, 18, 19,  -17, 21, 22,  23,
        -17, 25,  26, -17, 28,  29, 30,  31,
        -17, 33,  34, 35,  -17,
    };
    const SW = Fixed(i32, 1024);
    try std.testing.expectEqual(@as(usize, 12), SW.countSliceEq(&signed_wide_labels, -17));
    try std.testing.expectEqual(@as(usize, signed_wide_labels.len - 12), SW.countSliceNe(&signed_wide_labels, -17));
    const signed_wide_labels64 = [_]i64{
        -17, 1,   2,  -17, 4,   5,  -17, 7,
        8,   -17, 10, 11,  -17, 13, 14,  -17,
        16,  -17, 18, 19,  -17, 21, 22,  23,
        -17, 25,  26, -17, 28,  29, 30,  31,
        -17, 33,  34, 35,  -17,
    };
    const S64W = Fixed(i64, 1024);
    try std.testing.expectEqual(@as(usize, 12), S64W.countSliceEq(&signed_wide_labels64, -17));
    try std.testing.expectEqual(@as(usize, signed_wide_labels64.len - 12), S64W.countSliceNe(&signed_wide_labels64, -17));
    try std.testing.expectEqual(@as(usize, 4), B.countSliceNe(&expected_labels, 1));
    try std.testing.expectEqual(@as(usize, 4), B.countSliceLt(&expected_labels, 1));
    try std.testing.expectEqual(@as(usize, 9), B.countSliceLe(&expected_labels, 1));
    try std.testing.expectEqual(@as(usize, 5), B.countSliceGt(&expected_labels, 0));
    try std.testing.expectEqual(@as(usize, 9), B.countSliceGe(&expected_labels, 0));
    try std.testing.expectEqual(@as(usize, 5), B.countSliceInRange(&expected_labels, 1, 2));
    try std.testing.expectEqual(@as(usize, 4), B.countSliceInClosedRange(&expected_labels, 0, 0));
    try std.testing.expectEqual(@as(usize, 0), B.countSliceInRange(&expected_labels, 2, 1));
    try std.testing.expectEqual(@as(usize, 0), B.countSliceInRange(&expected_labels, 0, 0));
    try std.testing.expect(B.anySliceInRange(&expected_labels, 1, 2));
    try std.testing.expect(B.anySliceInClosedRange(&expected_labels, 0, 0));
    try std.testing.expect(!B.anySliceInRange(&expected_labels, 2, 1));
    try std.testing.expect(!B.allSliceInRange(&expected_labels, 1, 2));
    try std.testing.expect(B.allSliceInRange(&[_]u8{ 1, 1, 1 }, 1, 2));
    try std.testing.expect(B.allSliceInClosedRange(&[_]u8{ 0, 1, 1 }, 0, 1));
    try std.testing.expect(B.allSliceInRange(&[_]u8{}, 0, 0));
    const S8 = Fixed(i8, 128);
    const signed_range_edges = [_]i8{ -128, -127, -1, 0, 1, 2, 127 };
    try std.testing.expectEqual(@as(usize, 3), S8.countSliceInRange(&signed_range_edges, std.math.minInt(i8), 0));
    try std.testing.expectEqual(@as(usize, 3), S8.countSliceInRange(&signed_range_edges, -1, 2));
    try std.testing.expectEqual(@as(usize, 0), S8.countSliceInRange(&signed_range_edges, std.math.minInt(i8), std.math.minInt(i8)));
    try std.testing.expectEqual(@as(usize, 4), S8.countSliceInClosedRange(&signed_range_edges, -1, 2));
    try std.testing.expectEqual(@as(usize, 7), S8.countSliceInClosedRange(&signed_range_edges, std.math.minInt(i8), std.math.maxInt(i8)));
    try std.testing.expectEqual(@as(usize, 0), S8.countSliceInClosedRange(&signed_range_edges, 2, -1));
    try std.testing.expect(S8.anySliceInRange(&signed_range_edges, std.math.minInt(i8), 0));
    try std.testing.expect(S8.anySliceInClosedRange(&signed_range_edges, -1, 2));
    try std.testing.expect(!S8.anySliceInClosedRange(&signed_range_edges, 2, -1));
    try std.testing.expect(S8.allSliceInClosedRange(&signed_range_edges, std.math.minInt(i8), std.math.maxInt(i8)));
    try std.testing.expect(!S8.allSliceInRange(&signed_range_edges, -1, 2));
    const U16Range = Fixed(u16, 1024);
    const unsigned_range_edges = [_]u16{ 0, 1, 511, 512, 1535, 1536, 65535 };
    try std.testing.expectEqual(@as(usize, 2), U16Range.countSliceInRange(&unsigned_range_edges, 512, 1536));
    try std.testing.expectEqual(@as(usize, 6), U16Range.countSliceInRange(&unsigned_range_edges, 0, std.math.maxInt(u16)));
    try std.testing.expectEqual(@as(usize, 0), U16Range.countSliceInRange(&unsigned_range_edges, 1536, 512));
    try std.testing.expectEqual(@as(usize, 3), U16Range.countSliceInClosedRange(&unsigned_range_edges, 512, 1536));
    try std.testing.expectEqual(@as(usize, 7), U16Range.countSliceInClosedRange(&unsigned_range_edges, 0, std.math.maxInt(u16)));
    try std.testing.expectEqual(@as(usize, 0), U16Range.countSliceInClosedRange(&unsigned_range_edges, 1536, 512));
    try std.testing.expect(U16Range.anySliceInRange(&unsigned_range_edges, 512, 1536));
    try std.testing.expect(!U16Range.anySliceInRange(&unsigned_range_edges, 1536, 512));
    try std.testing.expect(U16Range.allSliceInClosedRange(&unsigned_range_edges, 0, std.math.maxInt(u16)));
    try std.testing.expect(!U16Range.allSliceInRange(&unsigned_range_edges, 512, 1536));
    try std.testing.expectEqual(@as(usize, 0), B.countSliceEq(&[_]u8{}, 1));
    const multilabel_expected = [_]u8{
        1, 0, 1,
        0, 1, 0,
        1, 1, 0,
        0, 0, 1,
    };
    const multilabel_predicted = [_]u8{
        1, 0, 0,
        0, 1, 0,
        1, 0, 0,
        0, 1, 1,
    };
    const multilabel_expected_flags = [_]bool{
        true,  false, true,
        false, true,  false,
        true,  true,  false,
        false, false, true,
    };
    const multilabel_probabilities = [_]f32{
        0.9, 0.2, 0.4,
        0.1, 0.8, 0.3,
        0.7, 0.4, 0.2,
        0.3, 0.6, 0.8,
    };
    const multilabel_probability_row_weights = [_]f32{ 1.0, 2.0, 3.0, 4.0 };
    const multilabel_probability_unit_weights = [_]f32{ 1.0, 1.0, 1.0, 1.0 };
    const negative_multilabel_probability_weights = [_]f32{ 1.0, 1.0, -1.0, 1.0 };
    try std.testing.expectApproxEqAbs(@as(f64, 0.1275), FV.multilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.multilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, f64).?,
        FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_unit_weights, 3, f64).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.13733333333333334), FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.4101826886675961), FV.multilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, f64, 0.000001).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.multilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, f64, 0.000001).?,
        FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_unit_weights, 3, f64, 0.000001).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.436263913685247), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64, 0.000001).?, 0.00001);
    const multilabel_logits = [_]f32{
        2.0,  -2.0, 0.0,
        -2.0, 2.0,  -2.0,
    };
    const multilabel_logits_expected = [_]bool{
        true,  false, true,
        false, true,  false,
    };
    const multilabel_row_weights = [_]f32{ 1.0, 3.0 };
    const multilabel_row_unit_weights = [_]f32{ 1.0, 1.0 };
    const negative_multilabel_row_weights = [_]f32{ 1.0, -1.0 };
    try std.testing.expectApproxEqAbs(@as(f64, 0.22129787262913472), FV.multilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.multilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64).?,
        FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_unit_weights, 3, f64).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.17411294183605355), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), FV.multilabelLogLossWithLogitsRowsSliceAs(&[_]f32{ 100.0, -100.0 }, &[_]bool{ true, false }, 2, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.008046916096984604), FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64, 0.25, 2.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64, 0.25, 2.0).?,
        FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_unit_weights, 3, f64, 0.25, 2.0).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.004549497208770744), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 3, f64, 0.25, 2.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.11064893631456736), FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64, 0.5, 0.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.08705647091802678), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 3, f64, 0.5, 0.0).?, 0.00001);
    const multilabel_threshold_counts = FV.multilabelMicroCountsFromScoreThresholdRowsSlice(&multilabel_probabilities, &multilabel_expected_flags, 3, 0.5).?;
    try std.testing.expectEqual(@as(usize, 4), multilabel_threshold_counts.true_positive);
    try std.testing.expectEqual(@as(usize, 1), multilabel_threshold_counts.false_positive);
    try std.testing.expectEqual(@as(usize, 5), multilabel_threshold_counts.true_negative);
    try std.testing.expectEqual(@as(usize, 2), multilabel_threshold_counts.false_negative);
    const multilabel_threshold_metrics = FV.multilabelMicroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), multilabel_threshold_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.8), multilabel_threshold_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), multilabel_threshold_metrics.recall.?, 0.00001);
    const weighted_multilabel_threshold_counts = FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_multilabel_threshold_counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_multilabel_threshold_counts.false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 12.0), weighted_multilabel_threshold_counts.true_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_multilabel_threshold_counts.false_negative, 0.00001);
    const weighted_multilabel_threshold_metrics = FV.weightedMultilabelMicroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 15.0), weighted_multilabel_threshold_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_threshold_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_threshold_metrics.recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 4.0), weighted_multilabel_threshold_metrics.specificity.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_threshold_metrics.f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 41.0 / 56.0), weighted_multilabel_threshold_metrics.balanced_accuracy.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 28.0), weighted_multilabel_threshold_metrics.matthews_correlation.?, 0.00001);
    const multilabel_threshold_macro_metrics = FV.multilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), multilabel_threshold_macro_metrics.macro_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), multilabel_threshold_macro_metrics.macro_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 18.0), multilabel_threshold_macro_metrics.macro_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), multilabel_threshold_macro_metrics.weighted_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), multilabel_threshold_macro_metrics.weighted_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 18.0), multilabel_threshold_macro_metrics.weighted_f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), multilabel_threshold_macro_metrics.valid_label_count);
    try std.testing.expectEqual(@as(usize, 6), multilabel_threshold_macro_metrics.weighted_support);
    const weighted_multilabel_threshold_macro_metrics = FV.weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 7.0 / 9.0), weighted_multilabel_threshold_macro_metrics.macro_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 15.0), weighted_multilabel_threshold_macro_metrics.macro_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.7508417508417509), weighted_multilabel_threshold_macro_metrics.macro_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 16.0 / 21.0), weighted_multilabel_threshold_macro_metrics.weighted_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_threshold_macro_metrics.weighted_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.733044733044733), weighted_multilabel_threshold_macro_metrics.weighted_f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), weighted_multilabel_threshold_macro_metrics.valid_label_count);
    try std.testing.expectApproxEqAbs(@as(f64, 14.0), weighted_multilabel_threshold_macro_metrics.weighted_support, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), FV.multilabelHammingLossFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, 0.5, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 15.0), FV.weightedMultilabelHammingLossFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), FV.multilabelSubsetAccuracyFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, 0.5, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2), FV.weightedMultilabelSubsetAccuracyFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64).?, 0.00001);
    const multilabel_threshold_jaccard = FV.multilabelJaccardFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), multilabel_threshold_jaccard.sample_average_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 7.0), multilabel_threshold_jaccard.micro_jaccard, 0.00001);
    try std.testing.expectEqual(@as(usize, 4), multilabel_threshold_jaccard.valid_row_count);
    try std.testing.expectEqual(@as(usize, 7), multilabel_threshold_jaccard.micro_union_count);
    const weighted_multilabel_threshold_jaccard = FV.weightedMultilabelJaccardFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.6), weighted_multilabel_threshold_jaccard.sample_average_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 9.0), weighted_multilabel_threshold_jaccard.micro_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_multilabel_threshold_jaccard.valid_row_weight, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 18.0), weighted_multilabel_threshold_jaccard.micro_union_weight, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), B.multilabelHammingLossRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64).?, 0.00001);
    const multilabel_jaccard = B.multilabelJaccardRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), multilabel_jaccard.sample_average_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 7.0), multilabel_jaccard.micro_jaccard, 0.00001);
    try std.testing.expectEqual(@as(usize, 4), multilabel_jaccard.valid_row_count);
    try std.testing.expectEqual(@as(usize, 7), multilabel_jaccard.micro_union_count);
    const multilabel_macro_metrics = B.multilabelMacroMetricsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), multilabel_macro_metrics.macro_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), multilabel_macro_metrics.macro_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 18.0), multilabel_macro_metrics.macro_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), multilabel_macro_metrics.weighted_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), multilabel_macro_metrics.weighted_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 18.0), multilabel_macro_metrics.weighted_f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), multilabel_macro_metrics.valid_label_count);
    try std.testing.expectEqual(@as(usize, 6), multilabel_macro_metrics.weighted_support);
    const multilabel_label_row_weights = [_]f64{ 1.0, 2.0, 3.0, 4.0 };
    const multilabel_label_unit_weights = [_]f64{ 1.0, 1.0, 1.0, 1.0 };
    const negative_multilabel_label_row_weights = [_]f64{ 1.0, -2.0, 3.0, 4.0 };
    const weighted_multilabel_micro_counts = B.weightedMultilabelMicroCountsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_row_weights).?;
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_multilabel_micro_counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_multilabel_micro_counts.false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 12.0), weighted_multilabel_micro_counts.true_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_multilabel_micro_counts.false_negative, 0.00001);
    const weighted_multilabel_micro_metrics = B.weightedMultilabelMicroMetricsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_row_weights).?;
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 15.0), weighted_multilabel_micro_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_micro_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_micro_metrics.recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 4.0), weighted_multilabel_micro_metrics.specificity.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_micro_metrics.f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 41.0 / 56.0), weighted_multilabel_micro_metrics.balanced_accuracy.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 13.0 / 28.0), weighted_multilabel_micro_metrics.matthews_correlation.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), B.weightedMultilabelHammingLossRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_unit_weights).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 15.0), B.weightedMultilabelHammingLossRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_row_weights).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), B.weightedMultilabelSubsetAccuracyRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_unit_weights).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2), B.weightedMultilabelSubsetAccuracyRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_row_weights).?, 0.00001);
    const weighted_multilabel_jaccard = B.weightedMultilabelJaccardRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_row_weights).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.6), weighted_multilabel_jaccard.sample_average_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 9.0), weighted_multilabel_jaccard.micro_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_multilabel_jaccard.valid_row_weight, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 18.0), weighted_multilabel_jaccard.micro_union_weight, 0.00001);
    const weighted_multilabel_macro_metrics = B.weightedMultilabelMacroMetricsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &multilabel_label_row_weights).?;
    try std.testing.expectApproxEqAbs(@as(f64, 7.0 / 9.0), weighted_multilabel_macro_metrics.macro_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 15.0), weighted_multilabel_macro_metrics.macro_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.7508417508417509), weighted_multilabel_macro_metrics.macro_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 16.0 / 21.0), weighted_multilabel_macro_metrics.weighted_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 7.0), weighted_multilabel_macro_metrics.weighted_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.733044733044733), weighted_multilabel_macro_metrics.weighted_f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), weighted_multilabel_macro_metrics.valid_label_count);
    try std.testing.expectApproxEqAbs(@as(f64, 14.0), weighted_multilabel_macro_metrics.weighted_support, 0.00001);
    const multilabel_micro_counts = B.multilabelMicroCountsRowsSlice(&multilabel_expected, &multilabel_predicted, 3, 1).?;
    try std.testing.expectEqual(@as(usize, 4), multilabel_micro_counts.true_positive);
    try std.testing.expectEqual(@as(usize, 1), multilabel_micro_counts.false_positive);
    try std.testing.expectEqual(@as(usize, 5), multilabel_micro_counts.true_negative);
    try std.testing.expectEqual(@as(usize, 2), multilabel_micro_counts.false_negative);
    const multilabel_micro_metrics = B.multilabelMicroMetricsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), multilabel_micro_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.8), multilabel_micro_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 3.0), multilabel_micro_metrics.recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 18.0 / @sqrt(@as(f64, 1260.0))), multilabel_micro_metrics.matthews_correlation.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), B.multilabelSubsetAccuracyRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), B.multilabelHammingLossRowsSliceAs(&multilabel_expected, &multilabel_predicted, 0, 1, f64));
    try std.testing.expectEqual(@as(?f64, null), B.multilabelHammingLossRowsSliceAs(multilabel_expected[0..11], &multilabel_predicted, 3, 1, f64));
    try std.testing.expectEqual(@as(?B.MultilabelJaccard(f64), null), B.multilabelJaccardRowsSliceAs(&[_]u8{ 0, 0, 0 }, &[_]u8{ 0, 0, 0 }, 3, 1, f64));
    try std.testing.expectEqual(@as(?B.MultilabelJaccard(f64), null), B.multilabelJaccardRowsSliceAs(&multilabel_expected, multilabel_predicted[0..10], 3, 1, f64));
    try std.testing.expectEqual(@as(?B.MultilabelMacroMetrics(f64), null), B.multilabelMacroMetricsRowsSliceAs(&[_]u8{ 0, 0, 0 }, &[_]u8{ 0, 0, 0 }, 3, 1, f64));
    var invalid_multilabel_probabilities = multilabel_probabilities;
    invalid_multilabel_probabilities[0] = 1.2;
    try std.testing.expectEqual(@as(?FV.BinaryClassificationCounts, null), FV.multilabelMicroCountsFromScoreThresholdRowsSlice(&multilabel_probabilities, &multilabel_expected_flags, 0, 0.5));
    try std.testing.expectEqual(@as(?FV.BinaryClassificationCounts, null), FV.multilabelMicroCountsFromScoreThresholdRowsSlice(multilabel_probabilities[0..11], &multilabel_expected_flags, 3, 0.5));
    try std.testing.expectEqual(@as(?FV.BinaryClassificationMetrics(f64), null), FV.multilabelMicroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, multilabel_expected_flags[0..10], 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(&[_]f32{}, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(multilabel_probabilities[0..11], &multilabel_expected_flags, &multilabel_probability_row_weights, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, multilabel_expected_flags[0..11], &multilabel_probability_row_weights, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, multilabel_probability_row_weights[0..3], 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &negative_multilabel_probability_weights, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedMultilabelMicroCountsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &[_]f32{0.0} ** 4, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationMetrics(f64), null), FV.weightedMultilabelMicroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 0, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.MultilabelMacroMetrics(f64), null), FV.multilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, multilabel_expected_flags[0..11], 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.MultilabelMacroMetrics(f64), null), FV.multilabelMacroMetricsFromScoreThresholdRowsSliceAs(&[_]f32{ 0.1, 0.2, 0.3 }, &[_]bool{ false, false, false }, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelMacroMetrics(f64), null), FV.weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 0, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelMacroMetrics(f64), null), FV.weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, multilabel_probability_row_weights[0..3], 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelMacroMetrics(f64), null), FV.weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &negative_multilabel_probability_weights, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelMacroMetrics(f64), null), FV.weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &[_]f32{0.0} ** 4, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelMacroMetrics(f64), null), FV.weightedMultilabelMacroMetricsFromScoreThresholdRowsSliceAs(&[_]f32{ 0.1, 0.2, 0.3 }, &[_]bool{ false, false, false }, &[_]f32{1.0}, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelHammingLossFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 0, 0.5, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelHammingLossFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, multilabel_probability_row_weights[0..3], 3, 0.5, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelSubsetAccuracyFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &negative_multilabel_probability_weights, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.MultilabelJaccard(f64), null), FV.multilabelJaccardFromScoreThresholdRowsSliceAs(&[_]f32{ 0.1, 0.2, 0.3 }, &[_]bool{ false, false, false }, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelJaccard(f64), null), FV.weightedMultilabelJaccardFromScoreThresholdRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &[_]f32{0.0} ** 4, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMultilabelJaccard(f64), null), FV.weightedMultilabelJaccardFromScoreThresholdRowsSliceAs(&[_]f32{ 0.1, 0.2, 0.3 }, &[_]bool{ false, false, false }, &[_]f32{1.0}, 3, 0.5, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 0, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelBrierScoreRowsSliceAs(multilabel_probabilities[0..11], &multilabel_expected_flags, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelBrierScoreRowsSliceAs(&invalid_multilabel_probabilities, &multilabel_expected_flags, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelLogLossRowsSliceAs(&multilabel_probabilities, multilabel_expected_flags[0..10], 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, 3, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&[_]f32{}, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(multilabel_probabilities[0..11], &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, multilabel_expected_flags[0..11], &multilabel_probability_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 0, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, multilabel_probability_row_weights[0..3], 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &negative_multilabel_probability_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &[_]f32{0.0} ** 4, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelBrierScoreRowsSliceAs(&[_]f32{ 1.2, 0.5, 0.5 }, &[_]bool{ true, false, true }, &[_]f32{1.0}, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&[_]f32{}, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(multilabel_probabilities[0..11], &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, multilabel_expected_flags[0..11], &multilabel_probability_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 0, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, multilabel_probability_row_weights[0..3], 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &negative_multilabel_probability_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &[_]f32{0.0} ** 4, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&[_]f32{ 1.2, 0.5, 0.5 }, &[_]bool{ true, false, true }, &[_]f32{1.0}, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossRowsSliceAs(&multilabel_probabilities, &multilabel_expected_flags, &multilabel_probability_row_weights, 3, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelLogLossWithLogitsRowsSliceAs(&[_]f32{}, &multilabel_logits_expected, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelLogLossWithLogitsRowsSliceAs(multilabel_logits[0..5], &multilabel_logits_expected, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, multilabel_logits_expected[0..5], 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 0, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&[_]f32{}, &multilabel_logits_expected, &multilabel_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(multilabel_logits[0..5], &multilabel_logits_expected, &multilabel_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, multilabel_logits_expected[0..5], &multilabel_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 0, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, multilabel_row_weights[0..1], 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &negative_multilabel_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelLogLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &[_]f32{0.0} ** 2, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelFocalLossWithLogitsRowsSliceAs(&[_]f32{}, &multilabel_logits_expected, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelFocalLossWithLogitsRowsSliceAs(multilabel_logits[0..5], &multilabel_logits_expected, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, multilabel_logits_expected[0..5], 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 0, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64, -0.1, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.multilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, 3, f64, 0.25, -1.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&[_]f32{}, &multilabel_logits_expected, &multilabel_row_weights, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(multilabel_logits[0..5], &multilabel_logits_expected, &multilabel_row_weights, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, multilabel_logits_expected[0..5], &multilabel_row_weights, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 0, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, multilabel_row_weights[0..1], 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &negative_multilabel_row_weights, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &[_]f32{0.0} ** 2, 3, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 3, f64, -0.1, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMultilabelFocalLossWithLogitsRowsSliceAs(&multilabel_logits, &multilabel_logits_expected, &multilabel_row_weights, 3, f64, 0.25, -1.0));
    try std.testing.expectEqual(@as(?B.MultilabelMacroMetrics(f64), null), B.multilabelMacroMetricsRowsSliceAs(&multilabel_expected, multilabel_predicted[0..10], 3, 1, f64));
    try std.testing.expectEqual(@as(?B.BinaryClassificationCounts, null), B.multilabelMicroCountsRowsSlice(&multilabel_expected, multilabel_predicted[0..10], 3, 1));
    try std.testing.expectEqual(@as(?B.BinaryClassificationMetrics(f64), null), B.multilabelMicroMetricsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 0, 1, f64));
    try std.testing.expectEqual(@as(?f64, null), B.multilabelSubsetAccuracyRowsSliceAs(&multilabel_expected, multilabel_predicted[0..10], 3, 1, f64));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationCounts(f64), null), B.weightedMultilabelMicroCountsRowsSliceAs(&multilabel_expected, multilabel_predicted[0..10], 3, 1, f64, &multilabel_label_row_weights));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationMetrics(f64), null), B.weightedMultilabelMicroMetricsRowsSliceAs(&multilabel_expected, &multilabel_predicted, 0, 1, f64, &multilabel_label_row_weights));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMultilabelHammingLossRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, multilabel_label_row_weights[0..3]));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMultilabelSubsetAccuracyRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &negative_multilabel_label_row_weights));
    try std.testing.expectEqual(@as(?B.WeightedMultilabelJaccard(f64), null), B.weightedMultilabelJaccardRowsSliceAs(&multilabel_expected, &multilabel_predicted, 3, 1, f64, &[_]f64{0.0} ** 4));
    try std.testing.expectEqual(@as(?B.WeightedMultilabelJaccard(f64), null), B.weightedMultilabelJaccardRowsSliceAs(&[_]u8{ 0, 0, 0 }, &[_]u8{ 0, 0, 0 }, 3, 1, f64, &[_]f64{1.0}));
    try std.testing.expectEqual(@as(?B.WeightedMultilabelMacroMetrics(f64), null), B.weightedMultilabelMacroMetricsRowsSliceAs(&[_]u8{ 0, 0, 0 }, &[_]u8{ 0, 0, 0 }, 3, 1, f64, &[_]f64{1.0}));
    const multiclass_expected = [_]u8{ 0, 1, 2, 1, 0, 2, 2, 1 };
    const multiclass_predicted = [_]u8{ 0, 2, 2, 1, 1, 0, 2, 1 };
    var confusion_matrix = [_]usize{0} ** 9;
    try std.testing.expectEqual(@as(?usize, multiclass_expected.len), B.multiclassConfusionMatrixSlice(&multiclass_expected, &multiclass_predicted, 3, &confusion_matrix));
    try std.testing.expectEqualSlices(usize, &.{ 1, 1, 0, 0, 2, 1, 1, 0, 2 }, &confusion_matrix);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), B.multiclassAccuracyFromConfusionMatrixAs(&confusion_matrix, 3, f64).?, 0.00001);
    const multiclass_jaccard = B.multiclassJaccardFromConfusionMatrixAs(&confusion_matrix, 3, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 9.0), multiclass_jaccard.macro_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 24.0), multiclass_jaccard.weighted_jaccard, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), multiclass_jaccard.valid_class_count);
    try std.testing.expectEqual(multiclass_expected.len, multiclass_jaccard.weighted_support);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 7.0), B.multiclassMatthewsCorrelationFromConfusionMatrixAs(&confusion_matrix, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 7.0), B.multiclassCohensKappaFromConfusionMatrixAs(&confusion_matrix, 3, f64).?, 0.00001);
    const multiclass_metrics = B.multiclassMetricsFromConfusionMatrixAs(&confusion_matrix, 3, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), multiclass_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 18.0), multiclass_metrics.macro_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 18.0), multiclass_metrics.macro_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 18.0), multiclass_metrics.macro_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), multiclass_metrics.weighted_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), multiclass_metrics.weighted_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 8.0), multiclass_metrics.weighted_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 9.0), multiclass_metrics.macro_jaccard.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 24.0), multiclass_metrics.weighted_jaccard.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 7.0), multiclass_metrics.matthews_correlation.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 7.0), multiclass_metrics.cohens_kappa.?, 0.00001);
    const multiclass_sample_weights = [_]f64{ 1.0, 0.5, 3.0, 2.0, 4.0, 3.0, 0.0, 1.5 };
    const negative_multiclass_sample_weights = [_]f64{ 1.0, 0.5, 3.0, -2.0, 4.0, 3.0, 0.0, 1.5 };
    var weighted_confusion_matrix = [_]f64{0} ** 9;
    try std.testing.expectApproxEqAbs(@as(f64, 15.0), B.weightedMulticlassConfusionMatrixSliceAs(&multiclass_expected, &multiclass_predicted, 3, f64, &multiclass_sample_weights, &weighted_confusion_matrix).?, 0.00001);
    try std.testing.expectEqualSlices(f64, &.{ 1.0, 4.0, 0.0, 0.0, 3.5, 0.5, 3.0, 0.0, 3.0 }, &weighted_confusion_matrix);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), B.weightedMulticlassAccuracyFromConfusionMatrixAs(f64, &weighted_confusion_matrix, 3).?, 0.00001);
    const weighted_multiclass_jaccard = B.weightedMulticlassJaccardFromConfusionMatrixAs(f64, &weighted_confusion_matrix, 3).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.3413461538461539), weighted_multiclass_jaccard.macro_jaccard, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.34294871794871795), weighted_multiclass_jaccard.weighted_jaccard, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), weighted_multiclass_jaccard.valid_class_count);
    try std.testing.expectApproxEqAbs(@as(f64, 15.0), weighted_multiclass_jaccard.weighted_support, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2877922382815766), B.weightedMulticlassMatthewsCorrelationFromConfusionMatrixAs(f64, &weighted_confusion_matrix, 3).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.26948051948051954), B.weightedMulticlassCohensKappaFromConfusionMatrixAs(f64, &weighted_confusion_matrix, 3).?, 0.00001);
    const weighted_multiclass_metrics = B.weightedMulticlassMetricsFromConfusionMatrixAs(f64, &weighted_confusion_matrix, 3).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), weighted_multiclass_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5246031746031746), weighted_multiclass_metrics.macro_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.525), weighted_multiclass_metrics.macro_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.4874989405881854), weighted_multiclass_metrics.macro_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5506349206349206), weighted_multiclass_metrics.weighted_precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), weighted_multiclass_metrics.weighted_recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.4890244936011526), weighted_multiclass_metrics.weighted_f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_multiclass_jaccard.macro_jaccard, weighted_multiclass_metrics.macro_jaccard.?, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_multiclass_jaccard.weighted_jaccard, weighted_multiclass_metrics.weighted_jaccard.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2877922382815766), weighted_multiclass_metrics.matthews_correlation.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.26948051948051954), weighted_multiclass_metrics.cohens_kappa.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 15.0), weighted_multiclass_metrics.weighted_support, 0.00001);
    const weighted_multiclass_metrics_from_labels = B.weightedMulticlassMetricsSliceAs(&multiclass_expected, &multiclass_predicted, 3, f64, &multiclass_sample_weights, &weighted_confusion_matrix).?;
    try std.testing.expectApproxEqAbs(weighted_multiclass_metrics.accuracy, weighted_multiclass_metrics_from_labels.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_multiclass_metrics.weighted_f1_score.?, weighted_multiclass_metrics_from_labels.weighted_f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassConfusionMatrixSliceAs(&multiclass_expected, &multiclass_predicted, 0, f64, &multiclass_sample_weights, &weighted_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassConfusionMatrixSliceAs(&multiclass_expected, &multiclass_predicted, 3, f64, multiclass_sample_weights[0..7], &weighted_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassConfusionMatrixSliceAs(&multiclass_expected, &multiclass_predicted, 3, f64, &negative_multiclass_sample_weights, &weighted_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassConfusionMatrixSliceAs(&multiclass_expected, &multiclass_predicted, 3, f64, &[_]f64{0.0} ** multiclass_expected.len, &weighted_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassConfusionMatrixSliceAs(&multiclass_expected, &multiclass_predicted, 3, f64, &multiclass_sample_weights, weighted_confusion_matrix[0..8]));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassAccuracyFromConfusionMatrixAs(f64, &[_]f64{0.0} ** 4, 2));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassMatthewsCorrelationFromConfusionMatrixAs(f64, &[_]f64{ 4.0, 0.0, 0.0, 0.0 }, 2));
    try std.testing.expectEqual(@as(?f64, null), B.weightedMulticlassCohensKappaFromConfusionMatrixAs(f64, &[_]f64{ 4.0, 0.0, 0.0, 0.0 }, 2));
    try std.testing.expectEqual(@as(?B.WeightedMulticlassJaccard(f64), null), B.weightedMulticlassJaccardFromConfusionMatrixAs(f64, &[_]f64{0.0} ** 4, 2));
    try std.testing.expectEqual(@as(?B.WeightedMulticlassMetrics(f64), null), B.weightedMulticlassMetricsFromConfusionMatrixAs(f64, &[_]f64{0.0} ** 4, 2));
    try std.testing.expectEqual(@as(?B.MulticlassJaccard(f64), null), B.multiclassJaccardFromConfusionMatrixAs(&[_]usize{0} ** 4, 2, f64));
    try std.testing.expectEqual(@as(?f64, null), B.multiclassMatthewsCorrelationFromConfusionMatrixAs(&[_]usize{ 4, 0, 0, 0 }, 2, f64));
    try std.testing.expectEqual(@as(?f64, null), B.multiclassCohensKappaFromConfusionMatrixAs(&[_]usize{ 4, 0, 0, 0 }, 2, f64));
    try std.testing.expectEqual(@as(?usize, null), B.multiclassConfusionMatrixSlice(&multiclass_expected, &multiclass_predicted, 0, &confusion_matrix));
    try std.testing.expectEqual(@as(?usize, null), B.multiclassConfusionMatrixSlice(&multiclass_expected, &multiclass_predicted, 3, confusion_matrix[0..8]));
    try std.testing.expectEqual(@as(?usize, null), B.multiclassConfusionMatrixSlice(&[_]u8{3}, &[_]u8{0}, 3, &confusion_matrix));
    try std.testing.expectEqual(@as(?B.MulticlassMetrics(f64), null), B.multiclassMetricsFromConfusionMatrixAs(&[_]usize{0} ** 4, 2, f64));
    const class_scores = [_]f32{
        0.1, 0.8, 0.1,
        0.6, 0.2, 0.5,
        0.4, 0.4, 0.2,
        0.3, 0.5, 0.4,
    };
    const topk_expected_labels = [_]usize{ 1, 2, 0, 2 };
    const topk_row_weights = [_]f32{ 1.0, 2.0, 3.0, 4.0 };
    const topk_unit_weights = [_]f32{ 1.0, 1.0, 1.0, 1.0 };
    const negative_topk_row_weights = [_]f32{ 1.0, 1.0, -1.0, 1.0 };
    var topk_score_scratch = [_]f32{0} ** 3;
    var topk_index_scratch = [_]usize{0} ** 3;
    var topk_label_indexes = [_]usize{0} ** 3;
    var predicted_from_scores = [_]usize{0} ** topk_expected_labels.len;
    try std.testing.expectEqual(@as(?usize, topk_expected_labels.len), FV.argmaxRowsSlice(&class_scores, 3, &predicted_from_scores));
    try std.testing.expectEqualSlices(usize, &.{ 1, 0, 0, 1 }, &predicted_from_scores);
    var score_confusion_matrix = [_]usize{0} ** 9;
    try std.testing.expectEqual(@as(?usize, topk_expected_labels.len), FV.multiclassConfusionMatrixFromScoreRowsSlice(&class_scores, &topk_expected_labels, 3, &score_confusion_matrix));
    try std.testing.expectEqualSlices(usize, &.{ 1, 0, 0, 0, 1, 0, 1, 1, 0 }, &score_confusion_matrix);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), B.multiclassAccuracyFromConfusionMatrixAs(&score_confusion_matrix, 3, f64).?, 0.00001);
    const score_metrics_from_scores = FV.multiclassMetricsFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, 3, &score_confusion_matrix, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), score_metrics_from_scores.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(B.multiclassMetricsFromConfusionMatrixAs(&score_confusion_matrix, 3, f64).?.macro_f1_score.?, score_metrics_from_scores.macro_f1_score.?, 0.00001);
    var weighted_score_confusion_matrix = [_]f64{0} ** 9;
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64, &weighted_score_confusion_matrix).?, 0.00001);
    try std.testing.expectEqualSlices(f64, &.{ 3.0, 0.0, 0.0, 0.0, 1.0, 0.0, 2.0, 4.0, 0.0 }, &weighted_score_confusion_matrix);
    const weighted_score_metrics_from_scores = FV.weightedMulticlassMetricsFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64, &weighted_score_confusion_matrix).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), weighted_score_metrics_from_scores.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_score_metrics_from_scores.weighted_support, 0.00001);
    try std.testing.expectEqual(@as(?usize, null), FV.argmaxRowsSlice(&class_scores, 0, &predicted_from_scores));
    try std.testing.expectEqual(@as(?usize, null), FV.argmaxRowsSlice(class_scores[0..11], 3, &predicted_from_scores));
    try std.testing.expectEqual(@as(?usize, null), FV.argmaxRowsSlice(&class_scores, 3, predicted_from_scores[0..3]));
    try std.testing.expectEqual(@as(?usize, null), FV.multiclassConfusionMatrixFromScoreRowsSlice(&class_scores, &[_]usize{3}, 3, &score_confusion_matrix));
    try std.testing.expectEqual(@as(?usize, null), FV.multiclassConfusionMatrixFromScoreRowsSlice(&class_scores, &topk_expected_labels, 3, score_confusion_matrix[0..8]));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&[_]f32{}, &topk_expected_labels, &topk_row_weights, 3, f64, &weighted_score_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(class_scores[0..11], &topk_expected_labels, &topk_row_weights, 3, f64, &weighted_score_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&class_scores, &[_]usize{3}, &topk_row_weights, 3, f64, &weighted_score_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, topk_row_weights[0..3], 3, f64, &weighted_score_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, &negative_topk_row_weights, 3, f64, &weighted_score_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, f64, &weighted_score_confusion_matrix));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassConfusionMatrixFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64, weighted_score_confusion_matrix[0..8]));
    try std.testing.expectEqual(@as(?FV.MulticlassMetrics(f64), null), FV.multiclassMetricsFromScoreRowsSliceAs(class_scores[0..11], &topk_expected_labels, 3, &score_confusion_matrix, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassMetrics(f64), null), FV.multiclassMetricsFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, 3, score_confusion_matrix[0..8], f64));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassMetrics(f64), null), FV.weightedMulticlassMetricsFromScoreRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64, weighted_score_confusion_matrix[0..8]));
    var topk_hits = [_]bool{false} ** topk_expected_labels.len;
    try std.testing.expectEqual(@as(?usize, topk_expected_labels.len), FV.topKHitsRowsSlice(&class_scores, &topk_expected_labels, 3, 1, &topk_hits, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual([_]bool{ true, false, true, false }, topk_hits);
    try std.testing.expectEqual(@as(?usize, 2), FV.topKHitCountRowsSlice(&class_scores, &topk_expected_labels, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual(@as(?usize, topk_expected_labels.len), FV.topKHitsRowsSlice(&class_scores, &topk_expected_labels, 3, 2, &topk_hits, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual([_]bool{ true, true, true, true }, topk_hits);
    try std.testing.expectEqual(@as(?usize, 4), FV.topKHitCountRowsSlice(&class_scores, &topk_expected_labels, 3, 2, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), FV.topKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.topKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64).?,
        FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &topk_unit_weights, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.topKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, 3, 2, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, 2, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64).?, 0.00001);
    var class_probabilities = [_]f32{0} ** class_scores.len;
    var class_log_probabilities = [_]f32{0} ** class_scores.len;
    try std.testing.expectEqual(@as(?usize, class_scores.len), FV.softmaxRowsSlice(&class_scores, 3, &class_probabilities));
    try std.testing.expectEqual(@as(?usize, class_scores.len), FV.logSoftmaxRowsSlice(&class_scores, 3, &class_log_probabilities));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), class_probabilities[0] + class_probabilities[1] + class_probabilities[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), class_probabilities[3] + class_probabilities[4] + class_probabilities[5], 0.00001);
    try std.testing.expectApproxEqAbs(@log(@as(f32, class_probabilities[1])), class_log_probabilities[1], 0.00001);
    var calibration_confidence_sum = [_]f64{0} ** 3;
    var calibration_correct_count = [_]usize{0} ** 3;
    var calibration_count = [_]usize{0} ** 3;
    try std.testing.expectApproxEqAbs(@as(f64, 0.09700650656293752), FV.multiclassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, 3, f64, &calibration_confidence_sum, &calibration_correct_count, &calibration_count).?, 0.00001);
    try std.testing.expectEqual([_]usize{ 0, 2, 0 }, calibration_correct_count);
    try std.testing.expectEqual([_]usize{ 0, 4, 0 }, calibration_count);
    var weighted_multiclass_calibration_confidence_sum = [_]f64{0} ** 3;
    var weighted_multiclass_calibration_correct_sum = [_]f64{0} ** 3;
    var weighted_multiclass_calibration_weight_sum = [_]f64{0} ** 3;
    try std.testing.expectApproxEqAbs(
        FV.multiclassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, 3, f64, &calibration_confidence_sum, &calibration_correct_count, &calibration_count).?,
        FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_unit_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.018866484197228583), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_row_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.811335158027714), weighted_multiclass_calibration_confidence_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_multiclass_calibration_correct_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_multiclass_calibration_weight_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5773397107522754), FV.multiclassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.multiclassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, f64).?,
        FV.weightedMulticlassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_unit_weights, 3, f64).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.621503433565101), FV.weightedMulticlassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_row_weights, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.9684667171526221), FV.multiclassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, f64, 0.000001).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.multiclassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, f64, 0.000001).?,
        FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_unit_weights, 3, f64, 0.000001).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 1.029817948877846), FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_row_weights, 3, f64, 0.000001).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.9684667171526221), FV.sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, 3, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, 3, f64).?,
        FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, &topk_unit_weights, 3, f64).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 1.0298179488778463), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64).?, 0.00001);
    var ovr_auc_score_scratch = [_]f32{0} ** topk_expected_labels.len;
    var ovr_auc_label_scratch = [_]bool{false} ** topk_expected_labels.len;
    var weighted_ovr_scratch = [_]f64{0} ** topk_expected_labels.len;
    const ovr_auc = FV.multiclassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, 3, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 8.0 / 9.0), ovr_auc.macro_auc, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0 / 12.0), ovr_auc.weighted_auc, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), ovr_auc.valid_class_count);
    try std.testing.expectEqual(topk_expected_labels.len, ovr_auc.weighted_support);
    const weighted_ovr_auc = FV.weightedMulticlassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.9047619047619048), weighted_ovr_auc.macro_auc, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.9142857142857143), weighted_ovr_auc.weighted_auc, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), weighted_ovr_auc.valid_class_count);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_ovr_auc.weighted_support, 0.00001);
    const ovr_average_precision = FV.multiclassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, 3, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), ovr_average_precision.macro_average_precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 7.0 / 8.0), ovr_average_precision.weighted_average_precision, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), ovr_average_precision.valid_class_count);
    try std.testing.expectEqual(topk_expected_labels.len, ovr_average_precision.weighted_support);
    const weighted_ovr_average_precision = FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.8666666666666667), weighted_ovr_average_precision.macro_average_precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.8800000000000001), weighted_ovr_average_precision.weighted_average_precision, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), weighted_ovr_average_precision.valid_class_count);
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), weighted_ovr_average_precision.weighted_support, 0.00001);
    try std.testing.expectEqual(@as(?usize, null), FV.topKHitsRowsSlice(&class_scores, &topk_expected_labels, 3, 0, &topk_hits, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual(@as(?usize, null), FV.topKHitsRowsSlice(&class_scores, &topk_expected_labels, 3, 1, topk_hits[0..3], &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual(@as(?usize, null), FV.topKHitCountRowsSlice(&class_scores, &[_]usize{3}, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual(@as(?usize, null), FV.topKHitCountRowsSlice(class_scores[0..11], &topk_expected_labels, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes));
    try std.testing.expectEqual(@as(?f64, null), FV.topKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, 3, 0, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.topKAccuracyRowsSliceAs(class_scores[0..11], &topk_expected_labels, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.topKAccuracyRowsSliceAs(&class_scores, &[_]usize{3}, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, 0, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(class_scores[0..11], &topk_expected_labels, &topk_row_weights, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &[_]usize{3}, &topk_row_weights, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, topk_row_weights[0..3], 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &negative_topk_row_weights, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, 1, &topk_score_scratch, &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedTopKAccuracyRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 3, 1, topk_score_scratch[0..2], &topk_index_scratch, &topk_label_indexes, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrRocAuc(f64), null), FV.multiclassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, 0, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrRocAuc(f64), null), FV.multiclassOvrRocAucRowsSliceAs(class_scores[0..11], &topk_expected_labels, 3, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrRocAuc(f64), null), FV.multiclassOvrRocAucRowsSliceAs(&class_scores, &[_]usize{3}, 3, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrRocAuc(f64), null), FV.multiclassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, 3, ovr_auc_score_scratch[0..3], &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrRocAuc(f64), null), FV.weightedMulticlassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 0, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrRocAuc(f64), null), FV.weightedMulticlassOvrRocAucRowsSliceAs(class_scores[0..11], &topk_expected_labels, &topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrRocAuc(f64), null), FV.weightedMulticlassOvrRocAucRowsSliceAs(&class_scores, &[_]usize{3}, &topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrRocAuc(f64), null), FV.weightedMulticlassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, topk_row_weights[0..3], 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrRocAuc(f64), null), FV.weightedMulticlassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, &negative_topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrRocAuc(f64), null), FV.weightedMulticlassOvrRocAucRowsSliceAs(&class_scores, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrAveragePrecision(f64), null), FV.multiclassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, 0, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrAveragePrecision(f64), null), FV.multiclassOvrAveragePrecisionRowsSliceAs(class_scores[0..11], &topk_expected_labels, 3, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrAveragePrecision(f64), null), FV.multiclassOvrAveragePrecisionRowsSliceAs(&class_scores, &[_]usize{3}, 3, &ovr_auc_score_scratch, &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.MulticlassOvrAveragePrecision(f64), null), FV.multiclassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, 3, ovr_auc_score_scratch[0..3], &ovr_auc_label_scratch, f64));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrAveragePrecision(f64), null), FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, &topk_row_weights, 0, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrAveragePrecision(f64), null), FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(class_scores[0..11], &topk_expected_labels, &topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrAveragePrecision(f64), null), FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(&class_scores, &[_]usize{3}, &topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrAveragePrecision(f64), null), FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, topk_row_weights[0..3], 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrAveragePrecision(f64), null), FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, &negative_topk_row_weights, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    try std.testing.expectEqual(@as(?FV.WeightedMulticlassOvrAveragePrecision(f64), null), FV.weightedMulticlassOvrAveragePrecisionRowsSliceAs(&class_scores, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, f64, &ovr_auc_score_scratch, &ovr_auc_label_scratch, &weighted_ovr_scratch));
    var invalid_class_probabilities = class_probabilities;
    invalid_class_probabilities[0] = 1.2;
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, 0, f64, &calibration_confidence_sum, &calibration_correct_count, &calibration_count));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassExpectedCalibrationErrorRowsSliceAs(class_probabilities[0..11], &topk_expected_labels, 3, 3, f64, &calibration_confidence_sum, &calibration_correct_count, &calibration_count));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &[_]usize{3}, 3, 3, f64, &calibration_confidence_sum, &calibration_correct_count, &calibration_count));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, 3, f64, calibration_confidence_sum[0..2], &calibration_correct_count, &calibration_count));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassExpectedCalibrationErrorRowsSliceAs(&invalid_class_probabilities, &topk_expected_labels, 3, 3, f64, &calibration_confidence_sum, &calibration_correct_count, &calibration_count));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&[_]f32{}, &topk_expected_labels, &topk_row_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(class_probabilities[0..11], &topk_expected_labels, &topk_row_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &[_]usize{3}, &topk_row_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, topk_row_weights[0..3], 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, &negative_topk_row_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_row_weights, 3, 0, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_row_weights, 3, 3, f64, weighted_multiclass_calibration_confidence_sum[0..2], &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassExpectedCalibrationErrorRowsSliceAs(&invalid_class_probabilities, &topk_expected_labels, &topk_row_weights, 3, 3, f64, &weighted_multiclass_calibration_confidence_sum, &weighted_multiclass_calibration_correct_sum, &weighted_multiclass_calibration_weight_sum));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, 0, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassBrierScoreRowsSliceAs(class_probabilities[0..11], &topk_expected_labels, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassBrierScoreRowsSliceAs(&class_probabilities, &[_]usize{3}, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassBrierScoreRowsSliceAs(&invalid_class_probabilities, &topk_expected_labels, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, 0, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassLogLossRowsSliceAs(class_probabilities[0..11], &topk_expected_labels, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassLogLossRowsSliceAs(&class_probabilities, &[_]usize{3}, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassLogLossRowsSliceAs(&invalid_class_probabilities, &topk_expected_labels, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.multiclassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, 3, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, 0, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(class_scores[0..11], &topk_expected_labels, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.sparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &[_]usize{3}, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(&[_]f32{}, &topk_expected_labels, &topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(class_probabilities[0..11], &topk_expected_labels, &topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(&class_probabilities, &[_]usize{1}, &topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, topk_row_weights[0..3], 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, &negative_topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(&class_probabilities, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassBrierScoreRowsSliceAs(&[_]f32{ 1.2, 0.0, 0.0 }, &[_]usize{0}, &[_]f32{1.0}, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&[_]f32{}, &topk_expected_labels, &topk_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(class_probabilities[0..11], &topk_expected_labels, &topk_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &[_]usize{1}, &topk_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, topk_row_weights[0..3], 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, &negative_topk_row_weights, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&[_]f32{ 1.2, 0.0, 0.0 }, &[_]usize{0}, &[_]f32{1.0}, 3, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedMulticlassLogLossRowsSliceAs(&class_probabilities, &topk_expected_labels, &topk_row_weights, 3, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&[_]f32{}, &topk_expected_labels, &topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(class_scores[0..11], &topk_expected_labels, &topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &[_]usize{1}, &topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, topk_row_weights[0..3], 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, &negative_topk_row_weights, 3, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedSparseSoftmaxCrossEntropyWithLogitsRowsSliceAs(&class_scores, &topk_expected_labels, &[_]f32{0.0} ** topk_expected_labels.len, 3, f64));
    try std.testing.expectEqual(@as(usize, 3), label_metrics.counts.true_positive);
    try std.testing.expectEqual(@as(usize, 2), label_metrics.counts.false_positive);
    try std.testing.expectEqual(@as(usize, 2), label_metrics.counts.true_negative);
    try std.testing.expectEqual(@as(usize, 2), label_metrics.counts.false_negative);
    try std.testing.expectEqual(expected_labels.len, label_metrics.counts.total());
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 9.0), label_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.6), label_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.6), label_metrics.recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), label_metrics.specificity.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.6), label_metrics.f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.55), label_metrics.balanced_accuracy.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.1), label_metrics.matthews_correlation.?, 0.00001);
    const threshold_scores = [_]f32{ 0.9, 0.7, 0.4, 0.2, 0.8, 0.1, 0.65, 0.3, 0.55 };
    const expected_positive_flags = [_]bool{ true, false, true, false, true, false, false, true, true };
    const threshold_counts = FV.binaryClassificationCountsFromScoreThresholdSlice(&threshold_scores, &expected_positive_flags, 0.5).?;
    try std.testing.expectEqual(label_metrics.counts, threshold_counts);
    const threshold_metrics = FV.binaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, 0.5, f64).?;
    try std.testing.expectEqual(label_metrics.counts, threshold_metrics.counts);
    try std.testing.expectApproxEqAbs(label_metrics.accuracy, threshold_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(label_metrics.f1_score.?, threshold_metrics.f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(label_metrics.matthews_correlation.?, threshold_metrics.matthews_correlation.?, 0.00001);
    const threshold_weights = [_]f32{ 1.0, 2.0, 1.0, 0.5, 1.5, 0.5, 2.0, 1.0, 1.0 };
    const weighted_threshold_counts = FV.weightedBinaryClassificationCountsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), weighted_threshold_counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_threshold_counts.false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_threshold_counts.true_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), weighted_threshold_counts.false_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.5), weighted_threshold_counts.total(), 0.00001);
    const weighted_threshold_metrics = FV.weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 0.5, f64).?;
    try std.testing.expectApproxEqAbs(weighted_threshold_counts.true_positive, weighted_threshold_metrics.counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_threshold_counts.false_positive, weighted_threshold_metrics.counts.false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_threshold_counts.true_negative, weighted_threshold_metrics.counts.true_negative, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_threshold_counts.false_negative, weighted_threshold_metrics.counts.false_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.5 / 10.5), weighted_threshold_metrics.accuracy, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 7.5), weighted_threshold_metrics.precision.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 5.5), weighted_threshold_metrics.recall.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 5.0), weighted_threshold_metrics.specificity.?, 0.00001);
    const threshold_candidates = [_]f32{ 0.3, 0.5, 0.75 };
    var weighted_threshold_sweep: [threshold_candidates.len]FV.WeightedBinaryThresholdSelection(f64) = undefined;
    try std.testing.expectEqual(@as(?usize, threshold_candidates.len), FV.weightedThresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &threshold_candidates, f64, &weighted_threshold_sweep));
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), weighted_threshold_sweep[0].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.5), weighted_threshold_sweep[0].metrics.counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_threshold_sweep[0].metrics.counts.false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_threshold_sweep[0].metrics.counts.true_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_threshold_sweep[0].metrics.counts.false_negative, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), weighted_threshold_sweep[1].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_threshold_metrics.f1_score.?, weighted_threshold_sweep[1].metrics.f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), weighted_threshold_sweep[2].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_threshold_sweep[2].metrics.counts.true_positive, 0.00001);
    var threshold_sweep: [threshold_candidates.len]FV.BinaryThresholdSelection(f64) = undefined;
    try std.testing.expectEqual(@as(?usize, threshold_candidates.len), FV.thresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &threshold_candidates, f64, &threshold_sweep));
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), threshold_sweep[0].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), threshold_sweep[0].metrics.f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), threshold_sweep[0].metrics.counts.true_positive);
    try std.testing.expectEqual(@as(usize, 2), threshold_sweep[0].metrics.counts.false_positive);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), threshold_sweep[1].threshold, 0.00001);
    try std.testing.expectEqual(label_metrics.counts, threshold_sweep[1].metrics.counts);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), threshold_sweep[2].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 7.0), threshold_sweep[2].metrics.f1_score.?, 0.00001);
    const best_threshold = FV.bestF1ThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_candidates, f64).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), best_threshold.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 6.0), best_threshold.metrics.f1_score.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), best_threshold.metrics.counts.true_positive);
    try std.testing.expectEqual(@as(usize, 2), best_threshold.metrics.counts.false_positive);
    const best_balanced_threshold = FV.bestBalancedAccuracyThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_candidates, f64).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), best_balanced_threshold.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), best_balanced_threshold.metrics.balanced_accuracy.?, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), best_balanced_threshold.metrics.counts.true_positive);
    try std.testing.expectEqual(@as(usize, 2), best_balanced_threshold.metrics.counts.false_positive);
    const best_weighted_threshold = FV.bestWeightedF1ThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &threshold_candidates, f64).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), best_weighted_threshold.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(weighted_threshold_sweep[0].metrics.f1_score.?, best_weighted_threshold.metrics.f1_score.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.5), best_weighted_threshold.metrics.counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), best_weighted_threshold.metrics.counts.false_positive, 0.00001);
    const best_weighted_balanced_threshold = FV.bestWeightedBalancedAccuracyThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &threshold_candidates, f64).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), best_weighted_balanced_threshold.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, (2.5 / 5.5 + 1.0) / 2.0), best_weighted_balanced_threshold.metrics.balanced_accuracy.?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), best_weighted_balanced_threshold.metrics.counts.true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), best_weighted_balanced_threshold.metrics.counts.false_positive, 0.00001);
    try std.testing.expectEqual(@as(?usize, null), FV.thresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &threshold_candidates, f64, threshold_sweep[0..2]));
    try std.testing.expectEqual(@as(?usize, null), FV.thresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{}, f64, &threshold_sweep));
    try std.testing.expectEqual(@as(?usize, null), FV.thresholdSweepSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_candidates, f64, &threshold_sweep));
    try std.testing.expectEqual(@as(?FV.BinaryThresholdSelection(f64), null), FV.bestF1ThresholdSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{}, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedBinaryClassificationCountsFromScoreThresholdSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedBinaryClassificationCountsFromScoreThresholdSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedBinaryClassificationCountsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationMetrics(f64), null), FV.weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationMetrics(f64), null), FV.weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationMetrics(f64), null), FV.weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], 0.5, f64));
    var negative_threshold_weights = threshold_weights;
    negative_threshold_weights[0] = -1.0;
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedBinaryClassificationCountsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationCounts(f64), null), FV.weightedBinaryClassificationCountsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationMetrics(f64), null), FV.weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, 0.5, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryClassificationMetrics(f64), null), FV.weightedBinaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, 0.5, f64));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedThresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &threshold_candidates, f64, weighted_threshold_sweep[0..2]));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedThresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &[_]f32{}, f64, &weighted_threshold_sweep));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedThresholdSweepSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, &threshold_candidates, f64, &weighted_threshold_sweep));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryThresholdSelection(f64), null), FV.bestWeightedF1ThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &[_]f32{}, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryThresholdSelection(f64), null), FV.bestWeightedF1ThresholdSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, &threshold_candidates, f64));
    try std.testing.expectEqual(@as(?FV.BinaryThresholdSelection(f64), null), FV.bestBalancedAccuracyThresholdSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{}, f64));
    try std.testing.expectEqual(@as(?FV.BinaryThresholdSelection(f64), null), FV.bestBalancedAccuracyThresholdSliceAs(&[_]f32{ 0.1, 0.2 }, &[_]bool{ true, true }, &threshold_candidates, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryThresholdSelection(f64), null), FV.bestWeightedBalancedAccuracyThresholdSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, &[_]f32{}, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryThresholdSelection(f64), null), FV.bestWeightedBalancedAccuracyThresholdSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, &threshold_candidates, f64));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryThresholdSelection(f64), null), FV.bestWeightedBalancedAccuracyThresholdSliceAs(&[_]f32{ 0.1, 0.2 }, &[_]bool{ true, true }, &[_]f32{ 1.0, 1.0 }, &threshold_candidates, f64));
    var auc_scratch_scores = [_]f32{0} ** threshold_scores.len;
    var auc_scratch_labels = [_]bool{false} ** threshold_scores.len;
    try std.testing.expectApproxEqAbs(@as(f64, 0.7), FV.rocAucScoreSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64).?, 0.00001);
    var weighted_auc_scratch = [_]f64{0} ** threshold_scores.len;
    try std.testing.expectApproxEqAbs(@as(f64, 0.7), FV.weightedRocAucScoreSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{1.0} ** threshold_scores.len, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 31.0 / 55.0), FV.weightedRocAucScoreSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 418.0 / 525.0), FV.averagePrecisionScoreSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64).?, 0.00001);
    var weighted_ap_scratch = [_]f64{0} ** threshold_scores.len;
    try std.testing.expectApproxEqAbs(@as(f64, 418.0 / 525.0), FV.weightedAveragePrecisionScoreSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{1.0} ** threshold_scores.len, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.7409137817806549), FV.weightedAveragePrecisionScoreSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch).?, 0.00001);
    var precision_recall_curve: [threshold_scores.len]FV.BinaryPrecisionRecallPoint(f64) = undefined;
    const precision_recall_count = FV.precisionRecallCurveSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, &precision_recall_curve).?;
    try std.testing.expectEqual(threshold_scores.len, precision_recall_count);
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), precision_recall_curve[0].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 1), precision_recall_curve[0].true_positive);
    try std.testing.expectEqual(@as(usize, 0), precision_recall_curve[0].false_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), precision_recall_curve[0].precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 5.0), precision_recall_curve[0].recall, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.55), precision_recall_curve[4].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), precision_recall_curve[4].true_positive);
    try std.testing.expectEqual(@as(usize, 2), precision_recall_curve[4].false_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 5.0), precision_recall_curve[4].precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 5.0), precision_recall_curve[4].recall, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), precision_recall_curve[8].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), precision_recall_curve[8].true_positive);
    try std.testing.expectEqual(@as(usize, 4), precision_recall_curve[8].false_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 9.0), precision_recall_curve[8].precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), precision_recall_curve[8].recall, 0.00001);
    var weighted_precision_recall_curve: [threshold_scores.len]FV.WeightedBinaryPrecisionRecallPoint(f64) = undefined;
    const weighted_precision_recall_count = FV.weightedPrecisionRecallCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_precision_recall_curve).?;
    try std.testing.expectEqual(threshold_scores.len, weighted_precision_recall_count);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), weighted_precision_recall_curve[1].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_precision_recall_curve[1].true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_precision_recall_curve[1].false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_precision_recall_curve[1].precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5 / 5.5), weighted_precision_recall_curve[1].recall, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.55), weighted_precision_recall_curve[4].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), weighted_precision_recall_curve[4].true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_precision_recall_curve[4].false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 7.5), weighted_precision_recall_curve[4].precision, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 5.5), weighted_precision_recall_curve[4].recall, 0.00001);
    var roc_curve: [threshold_scores.len]FV.BinaryRocPoint(f64) = undefined;
    const roc_curve_count = FV.rocCurveSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, &roc_curve).?;
    try std.testing.expectEqual(threshold_scores.len, roc_curve_count);
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), roc_curve[0].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 1), roc_curve[0].true_positive);
    try std.testing.expectEqual(@as(usize, 0), roc_curve[0].false_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 5.0), roc_curve[0].true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), roc_curve[0].false_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.65), roc_curve[3].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 2), roc_curve[3].true_positive);
    try std.testing.expectEqual(@as(usize, 2), roc_curve[3].false_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 5.0), roc_curve[3].true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0 / 4.0), roc_curve[3].false_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), roc_curve[8].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), roc_curve[8].true_positive);
    try std.testing.expectEqual(@as(usize, 4), roc_curve[8].false_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), roc_curve[8].true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), roc_curve[8].false_positive_rate, 0.00001);
    var weighted_roc_curve: [threshold_scores.len]FV.WeightedBinaryRocPoint(f64) = undefined;
    const weighted_roc_curve_count = FV.weightedRocCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve).?;
    try std.testing.expectEqual(threshold_scores.len, weighted_roc_curve_count);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), weighted_roc_curve[1].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_roc_curve[1].true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_roc_curve[1].false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5 / 5.5), weighted_roc_curve[1].true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_roc_curve[1].false_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.65), weighted_roc_curve[3].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_roc_curve[3].true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0), weighted_roc_curve[3].false_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5 / 5.5), weighted_roc_curve[3].true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.0 / 5.0), weighted_roc_curve[3].false_positive_rate, 0.00001);
    const ks_statistic = FV.kolmogorovSmirnovScoreSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), ks_statistic.statistic, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), ks_statistic.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), ks_statistic.true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), ks_statistic.false_positive_rate, 0.00001);
    const weighted_ks_unit = FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{1.0} ** threshold_scores.len, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch).?;
    try std.testing.expectApproxEqAbs(ks_statistic.statistic, weighted_ks_unit.statistic, 0.00001);
    try std.testing.expectApproxEqAbs(ks_statistic.threshold, weighted_ks_unit.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(ks_statistic.true_positive_rate, weighted_ks_unit.true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(ks_statistic.false_positive_rate, weighted_ks_unit.false_positive_rate, 0.00001);
    const weighted_ks_statistic = FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch).?;
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 11.0), weighted_ks_statistic.statistic, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), weighted_ks_statistic.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5 / 5.5), weighted_ks_statistic.true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_ks_statistic.false_positive_rate, 0.00001);
    const tied_ks_scores = [_]f32{ 0.8, 0.8, 0.4, 0.3 };
    const tied_ks_labels = [_]bool{ true, false, true, false };
    var tied_ks_scratch_scores = [_]f32{0} ** tied_ks_scores.len;
    var tied_ks_scratch_labels = [_]bool{false} ** tied_ks_scores.len;
    const tied_ks_statistic = FV.kolmogorovSmirnovScoreSliceAs(&tied_ks_scores, &tied_ks_labels, &tied_ks_scratch_scores, &tied_ks_scratch_labels, f64).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), tied_ks_statistic.statistic, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4), tied_ks_statistic.threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), tied_ks_statistic.true_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), tied_ks_statistic.false_positive_rate, 0.00001);
    var gain_lift_curve: [threshold_scores.len]FV.BinaryGainLiftPoint(f64) = undefined;
    const gain_lift_count = FV.gainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, &gain_lift_curve).?;
    try std.testing.expectEqual(threshold_scores.len, gain_lift_count);
    try std.testing.expectApproxEqAbs(@as(f32, 0.9), gain_lift_curve[0].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 1), gain_lift_curve[0].selected_count);
    try std.testing.expectEqual(@as(usize, 1), gain_lift_curve[0].true_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 9.0), gain_lift_curve[0].selection_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 5.0), gain_lift_curve[0].cumulative_gain, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 9.0 / 5.0), gain_lift_curve[0].lift, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.55), gain_lift_curve[4].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 5), gain_lift_curve[4].selected_count);
    try std.testing.expectEqual(@as(usize, 3), gain_lift_curve[4].true_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 9.0), gain_lift_curve[4].selection_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.0 / 5.0), gain_lift_curve[4].cumulative_gain, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 27.0 / 25.0), gain_lift_curve[4].lift, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), gain_lift_curve[8].threshold, 0.00001);
    try std.testing.expectEqual(@as(usize, 9), gain_lift_curve[8].selected_count);
    try std.testing.expectEqual(@as(usize, 5), gain_lift_curve[8].true_positive);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), gain_lift_curve[8].selection_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), gain_lift_curve[8].cumulative_gain, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), gain_lift_curve[8].lift, 0.00001);
    var weighted_gain_lift_curve: [threshold_scores.len]FV.WeightedBinaryGainLiftPoint(f64) = undefined;
    const weighted_gain_lift_count = FV.weightedGainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve).?;
    try std.testing.expectEqual(threshold_scores.len, weighted_gain_lift_count);
    try std.testing.expectApproxEqAbs(@as(f32, 0.8), weighted_gain_lift_curve[1].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_gain_lift_curve[1].selected_weight, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_gain_lift_curve[1].true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5 / 10.5), weighted_gain_lift_curve[1].selection_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5 / 5.5), weighted_gain_lift_curve[1].cumulative_gain, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 21.0 / 11.0), weighted_gain_lift_curve[1].lift, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.55), weighted_gain_lift_curve[4].threshold, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 7.5), weighted_gain_lift_curve[4].selected_weight, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5), weighted_gain_lift_curve[4].true_positive, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 7.5 / 10.5), weighted_gain_lift_curve[4].selection_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.5 / 5.5), weighted_gain_lift_curve[4].cumulative_gain, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 49.0 / 55.0), weighted_gain_lift_curve[4].lift, 0.00001);
    var tie_auc_scores = [_]f32{0} ** 2;
    var tie_auc_labels = [_]bool{false} ** 2;
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), FV.rocAucScoreSliceAs(&[_]f32{ 0.5, 0.5 }, &[_]bool{ true, false }, &tie_auc_scores, &tie_auc_labels, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), FV.averagePrecisionScoreSliceAs(&[_]f32{ 0.5, 0.5 }, &[_]bool{ true, false }, &tie_auc_scores, &tie_auc_labels, f64).?, 0.00001);
    var binary_calibration_confidence_sum = [_]f64{0} ** 4;
    var binary_calibration_positive_count = [_]usize{0} ** 4;
    var binary_calibration_count = [_]usize{0} ** 4;
    const binary_calibration = FV.binaryCalibrationSummarySliceAs(
        &threshold_scores,
        &expected_positive_flags,
        4,
        f64,
        &binary_calibration_confidence_sum,
        &binary_calibration_positive_count,
        &binary_calibration_count,
    ).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.3111111111111111), binary_calibration.expected_calibration_error, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.65), binary_calibration.maximum_calibration_error, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.22944444444444445), binary_calibration.brier_score, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 4.6 / 9.0), binary_calibration.average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0 / 9.0), binary_calibration.positive_rate, 0.00001);
    try std.testing.expectEqual(threshold_scores.len, binary_calibration.row_count);
    try std.testing.expectEqual(@as(usize, 4), binary_calibration.populated_bin_count);
    try std.testing.expectApproxEqAbs(@as(f64, 0.3), binary_calibration_confidence_sum[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.7), binary_calibration_confidence_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.9), binary_calibration_confidence_sum[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.7), binary_calibration_confidence_sum[3], 0.00001);
    try std.testing.expectEqual([_]usize{ 0, 2, 1, 2 }, binary_calibration_positive_count);
    try std.testing.expectEqual([_]usize{ 2, 2, 3, 2 }, binary_calibration_count);
    var reliability_curve: [4]FV.BinaryReliabilityPoint(f64) = undefined;
    const reliability_count = FV.binaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count, &reliability_curve).?;
    try std.testing.expectEqual(@as(usize, 4), reliability_count);
    try std.testing.expectEqual(@as(usize, 0), reliability_curve[0].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), reliability_curve[0].lower_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), reliability_curve[0].upper_bound, 0.00001);
    try std.testing.expectEqual(@as(usize, 2), reliability_curve[0].sample_count);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), reliability_curve[0].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), reliability_curve[0].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), reliability_curve[0].calibration_error, 0.00001);
    try std.testing.expectEqual(@as(usize, 1), reliability_curve[1].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), reliability_curve[1].lower_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), reliability_curve[1].upper_bound, 0.00001);
    try std.testing.expectEqual(@as(usize, 2), reliability_curve[1].sample_count);
    try std.testing.expectApproxEqAbs(@as(f64, 0.35), reliability_curve[1].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), reliability_curve[1].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.65), reliability_curve[1].calibration_error, 0.00001);
    try std.testing.expectEqual(@as(usize, 2), reliability_curve[2].bin_index);
    try std.testing.expectEqual(@as(usize, 3), reliability_curve[2].sample_count);
    try std.testing.expectApproxEqAbs(@as(f64, 1.9 / 3.0), reliability_curve[2].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0 / 3.0), reliability_curve[2].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.3), reliability_curve[2].calibration_error, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), reliability_curve[3].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), reliability_curve[3].lower_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), reliability_curve[3].upper_bound, 0.00001);
    try std.testing.expectEqual(@as(usize, 2), reliability_curve[3].sample_count);
    try std.testing.expectApproxEqAbs(@as(f64, 0.85), reliability_curve[3].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), reliability_curve[3].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), reliability_curve[3].calibration_error, 0.00001);
    var weighted_calibration_confidence_sum = [_]f64{0} ** 4;
    var weighted_calibration_positive_sum = [_]f64{0} ** 4;
    var weighted_calibration_weight_sum = [_]f64{0} ** 4;
    const weighted_calibration = FV.weightedBinaryCalibrationSummarySliceAs(
        &threshold_scores,
        &expected_positive_flags,
        &threshold_weights,
        4,
        f64,
        &weighted_calibration_confidence_sum,
        &weighted_calibration_positive_sum,
        &weighted_calibration_weight_sum,
    ).?;
    try std.testing.expectApproxEqAbs(@as(f64, 0.3904761904761904), weighted_calibration.expected_calibration_error, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.65), weighted_calibration.maximum_calibration_error, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.28309523809523807), weighted_calibration.brier_score, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.28309523809523807), FV.weightedBrierScoreSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5904761904761905), weighted_calibration.average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5238095238095238), weighted_calibration.positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 10.5), weighted_calibration.weight_sum, 0.00001);
    try std.testing.expectEqual(threshold_scores.len, weighted_calibration.row_count);
    try std.testing.expectEqual(@as(usize, 4), weighted_calibration.populated_bin_count);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), weighted_calibration_confidence_sum[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.7), weighted_calibration_confidence_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 3.25), weighted_calibration_confidence_sum[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.1), weighted_calibration_confidence_sum[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_calibration_positive_sum[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), weighted_calibration_positive_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_calibration_positive_sum[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_calibration_positive_sum[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_calibration_weight_sum[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), weighted_calibration_weight_sum[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0), weighted_calibration_weight_sum[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_calibration_weight_sum[3], 0.00001);
    var weighted_reliability_curve: [4]FV.WeightedBinaryReliabilityPoint(f64) = undefined;
    const weighted_reliability_count = FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve).?;
    try std.testing.expectEqual(@as(usize, 4), weighted_reliability_count);
    try std.testing.expectEqual(@as(usize, 0), weighted_reliability_curve[0].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_reliability_curve[0].lower_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), weighted_reliability_curve[0].upper_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_reliability_curve[0].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), weighted_reliability_curve[0].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), weighted_reliability_curve[0].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15), weighted_reliability_curve[0].calibration_error, 0.00001);
    try std.testing.expectEqual(@as(usize, 1), weighted_reliability_curve[1].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 2.0), weighted_reliability_curve[1].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.35), weighted_reliability_curve[1].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_reliability_curve[1].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.65), weighted_reliability_curve[1].calibration_error, 0.00001);
    try std.testing.expectEqual(@as(usize, 2), weighted_reliability_curve[2].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 5.0), weighted_reliability_curve[2].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.65), weighted_reliability_curve[2].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2), weighted_reliability_curve[2].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.45), weighted_reliability_curve[2].calibration_error, 0.00001);
    try std.testing.expectEqual(@as(usize, 3), weighted_reliability_curve[3].bin_index);
    try std.testing.expectApproxEqAbs(@as(f64, 0.75), weighted_reliability_curve[3].lower_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_reliability_curve[3].upper_bound, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 2.5), weighted_reliability_curve[3].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.84), weighted_reliability_curve[3].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), weighted_reliability_curve[3].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.16), weighted_reliability_curve[3].calibration_error, 0.00001);
    var unit_weighted_reliability_curve: [4]FV.WeightedBinaryReliabilityPoint(f64) = undefined;
    try std.testing.expectEqual(@as(?usize, 4), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{1.0} ** threshold_scores.len, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &unit_weighted_reliability_curve));
    try std.testing.expectApproxEqAbs(reliability_curve[2].average_confidence, unit_weighted_reliability_curve[2].average_confidence, 0.00001);
    try std.testing.expectApproxEqAbs(reliability_curve[2].observed_positive_rate, unit_weighted_reliability_curve[2].observed_positive_rate, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, @floatFromInt(reliability_curve[2].sample_count)), unit_weighted_reliability_curve[2].weight_sum, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.22944444444444445), FV.brierScoreSliceAs(&threshold_scores, &expected_positive_flags, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.6254337333027108), FV.binaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, f64, 0.000001).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.7457160257828664), FV.weightedBinaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, 0.000001).?, 0.00001);
    const binary_logits = [_]f32{ -2.0, 0.0, 2.0 };
    const binary_logits_labels = [_]bool{ false, true, true };
    const binary_logits_alt_labels = [_]bool{ false, true, false };
    const binary_logits_weights = [_]f32{ 1.0, 2.0, 3.0 };
    const binary_logits_unit_weights = [_]f32{ 1.0, 1.0, 1.0 };
    const negative_binary_logits_weights = [_]f32{ 1.0, -1.0, 1.0 };
    try std.testing.expectApproxEqAbs(@as(f64, 0.315667734), FV.binaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.binaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64).?,
        FV.weightedBinaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &binary_logits_unit_weights, f64).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 1.315667734215297), FV.weightedBinaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_alt_labels, &binary_logits_weights, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), FV.binaryLogLossWithLogitsSliceAs(&[_]f32{ 100.0, -100.0 }, &[_]bool{ true, false }, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.01504175387341232), FV.binaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64, 0.25, 2.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(
        FV.binaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64, 0.25, 2.0).?,
        FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &binary_logits_unit_weights, f64, 0.25, 2.0).?,
        0.00001,
    );
    try std.testing.expectApproxEqAbs(@as(f64, 0.6334453288990988), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_alt_labels, &binary_logits_weights, f64, 0.25, 2.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.15783386710764843), FV.binaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64, 0.5, 0.0).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.6578338671076485), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_alt_labels, &binary_logits_weights, f64, 0.5, 0.0).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.brierScoreSliceAs(&[_]f32{}, &expected_positive_flags, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.brierScoreSliceAs(&[_]f32{1.2}, &[_]bool{true}, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBrierScoreSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBrierScoreSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBrierScoreSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBrierScoreSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBrierScoreSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, f64));
    try std.testing.expectEqual(@as(?FV.BinaryCalibrationSummary(f64), null), FV.binaryCalibrationSummarySliceAs(&[_]f32{}, &expected_positive_flags, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count));
    try std.testing.expectEqual(@as(?FV.BinaryCalibrationSummary(f64), null), FV.binaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, 0, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count));
    try std.testing.expectEqual(@as(?FV.BinaryCalibrationSummary(f64), null), FV.binaryCalibrationSummarySliceAs(&threshold_scores, &[_]bool{ true, false }, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count));
    try std.testing.expectEqual(@as(?FV.BinaryCalibrationSummary(f64), null), FV.binaryCalibrationSummarySliceAs(&[_]f32{1.2}, &[_]bool{true}, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count));
    try std.testing.expectEqual(@as(?FV.BinaryCalibrationSummary(f64), null), FV.binaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, 4, f64, binary_calibration_confidence_sum[0..3], &binary_calibration_positive_count, &binary_calibration_count));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 0, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?FV.WeightedBinaryCalibrationSummary(f64), null), FV.weightedBinaryCalibrationSummarySliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 4, f64, weighted_calibration_confidence_sum[0..3], &weighted_calibration_positive_sum, &weighted_calibration_weight_sum));
    try std.testing.expectEqual(@as(?usize, null), FV.binaryReliabilityCurveSliceAs(&[_]f32{}, &expected_positive_flags, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count, &reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.binaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, 0, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count, &reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.binaryReliabilityCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count, &reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.binaryReliabilityCurveSliceAs(&[_]f32{1.2}, &[_]bool{true}, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count, &reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.binaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, 4, f64, binary_calibration_confidence_sum[0..3], &binary_calibration_positive_count, &binary_calibration_count, &reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.binaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, 4, f64, &binary_calibration_confidence_sum, &binary_calibration_positive_count, &binary_calibration_count, reliability_curve[0..3]));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 0, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 4, f64, weighted_calibration_confidence_sum[0..3], &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, &weighted_reliability_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedBinaryReliabilityCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, 4, f64, &weighted_calibration_confidence_sum, &weighted_calibration_positive_sum, &weighted_calibration_weight_sum, weighted_reliability_curve[0..3]));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryLogLossSliceAs(&threshold_scores, &[_]bool{ true, false }, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, f64, 0.000001));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, 0.5));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryLogLossWithLogitsSliceAs(&[_]f32{}, &binary_logits_labels, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryLogLossWithLogitsSliceAs(&binary_logits, &[_]bool{ true, false }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossWithLogitsSliceAs(&[_]f32{}, &binary_logits_labels, &binary_logits_weights, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossWithLogitsSliceAs(&binary_logits, &[_]bool{ true, false }, &binary_logits_weights, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, binary_logits_weights[0..2], f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &negative_binary_logits_weights, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryLogLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &[_]f32{0.0} ** binary_logits.len, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryFocalLossWithLogitsSliceAs(&[_]f32{}, &binary_logits_labels, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryFocalLossWithLogitsSliceAs(&binary_logits, &[_]bool{ true, false }, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64, -0.1, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.binaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, f64, 0.25, -1.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&[_]f32{}, &binary_logits_labels, &binary_logits_weights, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &[_]bool{ true, false }, &binary_logits_weights, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, binary_logits_weights[0..2], f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &negative_binary_logits_weights, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &[_]f32{0.0} ** binary_logits.len, f64, 0.25, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &binary_logits_weights, f64, -0.1, 2.0));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedBinaryFocalLossWithLogitsSliceAs(&binary_logits, &binary_logits_labels, &binary_logits_weights, f64, 0.25, -1.0));
    try std.testing.expectEqual(@as(?f64, null), FV.rocAucScoreSliceAs(&[_]f32{}, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.rocAucScoreSliceAs(&[_]f32{ 0.1, 0.2 }, &[_]bool{ true, true }, &tie_auc_scores, &tie_auc_labels, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.rocAucScoreSliceAs(&[_]f32{ 0.1, 0.2 }, &[_]bool{ false, false }, &tie_auc_scores, &tie_auc_labels, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedRocAucScoreSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedRocAucScoreSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedRocAucScoreSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedRocAucScoreSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedRocAucScoreSliceAs(&threshold_scores, &[_]bool{true} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedRocAucScoreSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.averagePrecisionScoreSliceAs(&[_]f32{}, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.averagePrecisionScoreSliceAs(&[_]f32{ 0.1, 0.2 }, &[_]bool{ false, false }, &tie_auc_scores, &tie_auc_labels, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedAveragePrecisionScoreSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedAveragePrecisionScoreSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedAveragePrecisionScoreSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedAveragePrecisionScoreSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch));
    try std.testing.expectEqual(@as(?f64, null), FV.weightedAveragePrecisionScoreSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch));
    try std.testing.expectEqual(@as(?usize, null), FV.precisionRecallCurveSliceAs(&[_]f32{}, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, &precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.precisionRecallCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &auc_scratch_scores, &auc_scratch_labels, f64, &precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.precisionRecallCurveSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &auc_scratch_scores, &auc_scratch_labels, f64, &precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.precisionRecallCurveSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, precision_recall_curve[0..8]));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedPrecisionRecallCurveSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedPrecisionRecallCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedPrecisionRecallCurveSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedPrecisionRecallCurveSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedPrecisionRecallCurveSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_precision_recall_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedPrecisionRecallCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, weighted_precision_recall_curve[0..8]));
    try std.testing.expectEqual(@as(?usize, null), FV.rocCurveSliceAs(&[_]f32{}, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, &roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.rocCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &auc_scratch_scores, &auc_scratch_labels, f64, &roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.rocCurveSliceAs(&threshold_scores, &[_]bool{true} ** threshold_scores.len, &auc_scratch_scores, &auc_scratch_labels, f64, &roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.rocCurveSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &auc_scratch_scores, &auc_scratch_labels, f64, &roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.rocCurveSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, roc_curve[0..8]));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&threshold_scores, &[_]bool{true} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_roc_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedRocCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, weighted_roc_curve[0..8]));
    try std.testing.expectEqual(@as(?usize, null), FV.gainLiftCurveSliceAs(&[_]f32{}, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, &gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.gainLiftCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &auc_scratch_scores, &auc_scratch_labels, f64, &gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.gainLiftCurveSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &auc_scratch_scores, &auc_scratch_labels, f64, &gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.gainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64, gain_lift_curve[0..8]));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, &weighted_gain_lift_curve));
    try std.testing.expectEqual(@as(?usize, null), FV.weightedGainLiftCurveSliceAs(&threshold_scores, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_ap_scratch, weighted_gain_lift_curve[0..8]));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.kolmogorovSmirnovScoreSliceAs(&[_]f32{}, &expected_positive_flags, &auc_scratch_scores, &auc_scratch_labels, f64));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.kolmogorovSmirnovScoreSliceAs(&threshold_scores, &[_]bool{ true, false }, &auc_scratch_scores, &auc_scratch_labels, f64));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.kolmogorovSmirnovScoreSliceAs(&threshold_scores, &[_]bool{true} ** threshold_scores.len, &auc_scratch_scores, &auc_scratch_labels, f64));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.kolmogorovSmirnovScoreSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &auc_scratch_scores, &auc_scratch_labels, f64));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&[_]f32{}, &expected_positive_flags, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &[_]bool{ true, false }, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &expected_positive_flags, threshold_weights[0..8], f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &expected_positive_flags, &negative_threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &[_]bool{true} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &[_]bool{false} ** threshold_scores.len, &threshold_weights, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryKolmogorovSmirnov(f64), null), FV.weightedKolmogorovSmirnovScoreSliceAs(&threshold_scores, &expected_positive_flags, &[_]f32{0.0} ** threshold_scores.len, f64, &auc_scratch_scores, &auc_scratch_labels, &weighted_auc_scratch));
    try std.testing.expectEqual(@as(?FV.BinaryClassificationCounts, null), FV.binaryClassificationCountsFromScoreThresholdSlice(&[_]f32{}, &expected_positive_flags, 0.5));
    try std.testing.expectEqual(@as(?FV.BinaryClassificationCounts, null), FV.binaryClassificationCountsFromScoreThresholdSlice(&threshold_scores, &[_]bool{ true, false }, 0.5));
    try std.testing.expectEqual(@as(?FV.BinaryClassificationMetrics(f64), null), FV.binaryClassificationMetricsFromScoreThresholdSliceAs(&threshold_scores, &[_]bool{ true, false }, 0.5, f64));
    try std.testing.expectEqual(@as(?B.BinaryClassificationCounts, null), B.binaryClassificationCountsSlice(&[_]u8{}, &predicted_labels, 1));
    try std.testing.expectEqual(@as(?B.BinaryClassificationMetrics(f64), null), B.binaryClassificationMetricsSliceAs(&expected_labels, &[_]u8{ 1, 1 }, 1, f64));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationCounts(f64), null), B.weightedBinaryClassificationCountsSliceAs(&[_]u8{}, &predicted_labels, 1, f64, &label_weights));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationCounts(f64), null), B.weightedBinaryClassificationCountsSliceAs(&expected_labels, &[_]u8{ 1, 1 }, 1, f64, &label_weights));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationCounts(f64), null), B.weightedBinaryClassificationCountsSliceAs(&expected_labels, &predicted_labels, 1, f64, label_weights[0..8]));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationCounts(f64), null), B.weightedBinaryClassificationCountsSliceAs(&expected_labels, &predicted_labels, 1, f64, &negative_label_weights));
    try std.testing.expectEqual(@as(?B.WeightedBinaryClassificationMetrics(f64), null), B.weightedBinaryClassificationMetricsSliceAs(&expected_labels, &predicted_labels, 1, f64, &[_]f64{0.0} ** expected_labels.len));
    const no_positive_metrics = B.binaryClassificationMetricsSliceAs(&[_]u8{ 0, 0, 0 }, &[_]u8{ 0, 0, 0 }, 1, f64).?;
    try std.testing.expectEqual(@as(?f64, null), no_positive_metrics.precision);
    try std.testing.expectEqual(@as(?f64, null), no_positive_metrics.recall);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), no_positive_metrics.specificity.?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), no_positive_metrics.f1_score);
    try std.testing.expectEqual(@as(?f64, null), no_positive_metrics.balanced_accuracy);
    try std.testing.expectEqual(@as(?f64, null), no_positive_metrics.matthews_correlation);

    var zscores = [_]f32{0} ** stats_input.len;
    try std.testing.expectEqual(stats_input.len, FV.standardizeZScoreSliceAs(&stats_input, &zscores, f64, 0.0));
    try std.testing.expectApproxEqAbs(@as(f32, -1.3416408), zscores[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -0.4472136), zscores[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.4472136), zscores[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.3416408), zscores[3], 0.00001);
    const constant_norm = [_]f32{ 7.0, 7.0, 7.0 };
    var constant_zscores = [_]f32{0} ** constant_norm.len;
    try std.testing.expectEqual(constant_norm.len, FV.standardizeZScoreSliceAs(&constant_norm, &constant_zscores, f64, 0.0));
    try std.testing.expectEqual([_]f32{ 0.0, 0.0, 0.0 }, constant_zscores);
    try std.testing.expectEqual(@as(usize, 0), FV.standardizeZScoreSliceAs(&[_]f32{}, &constant_zscores, f64, 0.0));
    try std.testing.expectEqual(@as(?usize, constant_norm.len), FV.standardizeZScoreSliceCheckedAs(&constant_norm, &constant_zscores, f64, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeZScoreSliceCheckedAs(&constant_norm, constant_zscores[0 .. constant_norm.len - 1], f64, 0.0));
    const row_zscore_input = [_]f32{
        1.0, 2.0, 3.0,
        7.0, 7.0, 7.0,
    };
    var row_zscores = [_]f32{0} ** row_zscore_input.len;
    try std.testing.expectEqual(row_zscore_input.len, FV.standardizeZScoreRowsSliceAs(&row_zscore_input, 3, &row_zscores, f64, 0.25));
    try std.testing.expectApproxEqAbs(@as(f32, -1.2247449), row_zscores[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), row_zscores[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.2247449), row_zscores[2], 0.00001);
    try std.testing.expectEqual(@as(f32, 0.25), row_zscores[3]);
    try std.testing.expectEqual(@as(f32, 0.25), row_zscores[4]);
    try std.testing.expectEqual(@as(f32, 0.25), row_zscores[5]);
    try std.testing.expectEqual(@as(?usize, row_zscore_input.len), FV.standardizeZScoreRowsSliceCheckedAs(&row_zscore_input, 3, &row_zscores, f64, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeZScoreRowsSliceCheckedAs(&row_zscore_input, 3, row_zscores[0..5], f64, 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.standardizeZScoreRowsSliceCheckedAs(row_zscore_input[0..5], 3, row_zscores[0..5], f64, 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.standardizeZScoreRowsSliceCheckedAs(&row_zscore_input, 0, &row_zscores, f64, 0.25));
    const masked_zscore_input = [_]f32{ -2.0, 1.0, 3.0, -4.0, 5.0 };
    var masked_zscores = [_]f32{0} ** masked_zscore_input.len;
    try std.testing.expectEqual(@as(usize, 3), FV.standardizeZScoreSliceWhereAs(&masked_zscore_input, &masked_zscores, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual(@as(f32, -9.0), masked_zscores[0]);
    try std.testing.expectApproxEqAbs(@as(f32, -1.2247449), masked_zscores[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), masked_zscores[2], 0.00001);
    try std.testing.expectEqual(@as(f32, -9.0), masked_zscores[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 1.2247449), masked_zscores[4], 0.00001);
    var masked_constant_zscores = [_]f32{0} ** constant_norm.len;
    try std.testing.expectEqual(constant_norm.len, FV.standardizeZScoreSliceWhereAs(&constant_norm, &masked_constant_zscores, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual([_]f32{ 0.25, 0.25, 0.25 }, masked_constant_zscores);
    try std.testing.expectEqual(@as(usize, 0), FV.standardizeZScoreSliceWhereAs(&[_]f32{ -3.0, -1.0 }, &masked_zscores, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual(@as(?usize, constant_norm.len), FV.standardizeZScoreSliceWhereCheckedAs(&constant_norm, &masked_constant_zscores, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeZScoreSliceWhereCheckedAs(&constant_norm, masked_constant_zscores[0 .. constant_norm.len - 1], positiveF32, f64, 0.25, -9.0));
    var constant_out = [_]f32{0} ** constant_norm.len;
    const robust_input = [_]f32{ 1.0, 2.0, 3.0, 4.0, 100.0 };
    var robust_scratch = [_]f32{0} ** robust_input.len;
    var robust_output = [_]f32{0} ** robust_input.len;
    try std.testing.expectEqual(robust_input.len, FV.standardizeRobustIqrSliceAs(&robust_input, &robust_output, &robust_scratch, f64, 0.0));
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), robust_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), robust_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), robust_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), robust_output[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 48.5), robust_output[4], 0.00001);
    try std.testing.expectEqual(constant_norm.len, FV.standardizeRobustIqrSliceAs(&constant_norm, &constant_out, &robust_scratch, f64, 0.25));
    try std.testing.expectEqual([_]f32{ 0.25, 0.25, 0.25 }, constant_out);
    try std.testing.expectEqual(@as(usize, 0), FV.standardizeRobustIqrSliceAs(&[_]f32{}, &robust_output, &robust_scratch, f64, 0.0));
    try std.testing.expectEqual(@as(?usize, robust_input.len), FV.standardizeRobustIqrSliceCheckedAs(&robust_input, &robust_output, &robust_scratch, f64, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustIqrSliceCheckedAs(&robust_input, robust_output[0 .. robust_input.len - 1], &robust_scratch, f64, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustIqrSliceCheckedAs(&robust_input, &robust_output, robust_scratch[0 .. robust_input.len - 1], f64, 0.0));
    const row_robust_input = [_]f32{
        1.0, 2.0, 3.0, 4.0, 100.0,
        7.0, 7.0, 7.0, 7.0, 7.0,
    };
    var row_robust_iqr_output = [_]f32{0} ** row_robust_input.len;
    var row_robust_scratch = [_]f32{0} ** 5;
    try std.testing.expectEqual(row_robust_input.len, FV.standardizeRobustIqrRowsSliceAs(&row_robust_input, 5, &row_robust_iqr_output, &row_robust_scratch, f64, 0.25));
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), row_robust_iqr_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), row_robust_iqr_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), row_robust_iqr_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), row_robust_iqr_output[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 48.5), row_robust_iqr_output[4], 0.00001);
    try std.testing.expectEqual([_]f32{ 0.25, 0.25, 0.25, 0.25, 0.25 }, row_robust_iqr_output[5..10].*);
    try std.testing.expectEqual(@as(?usize, row_robust_input.len), FV.standardizeRobustIqrRowsSliceCheckedAs(&row_robust_input, 5, &row_robust_iqr_output, &row_robust_scratch, f64, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustIqrRowsSliceCheckedAs(&row_robust_input, 5, row_robust_iqr_output[0..9], &row_robust_scratch, f64, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustIqrRowsSliceCheckedAs(&row_robust_input, 5, &row_robust_iqr_output, row_robust_scratch[0..4], f64, 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.standardizeRobustIqrRowsSliceCheckedAs(row_robust_input[0..9], 5, row_robust_iqr_output[0..9], &row_robust_scratch, f64, 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.standardizeRobustIqrRowsSliceCheckedAs(&row_robust_input, 0, &row_robust_iqr_output, &row_robust_scratch, f64, 0.25));
    const masked_robust_input = [_]f32{ -2.0, 1.0, 3.0, -4.0, 5.0, 100.0 };
    var masked_robust_output = [_]f32{0} ** masked_robust_input.len;
    var masked_robust_scratch = [_]f32{0} ** masked_robust_input.len;
    var masked_robust_selected = [_]f32{0} ** masked_robust_input.len;
    try std.testing.expectEqual(@as(usize, 4), FV.standardizeRobustIqrSliceWhereAs(&masked_robust_input, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual(@as(f32, -9.0), masked_robust_output[0]);
    try std.testing.expectApproxEqAbs(@as(f32, -0.114285715), masked_robust_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -0.03809524), masked_robust_output[2], 0.00001);
    try std.testing.expectEqual(@as(f32, -9.0), masked_robust_output[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 0.03809524), masked_robust_output[4], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 3.6571429), masked_robust_output[5], 0.00001);
    try std.testing.expectEqual(@as(usize, 0), FV.standardizeRobustIqrSliceWhereAs(&[_]f32{ -3.0, -1.0 }, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual(@as(?usize, 4), FV.standardizeRobustIqrSliceWhereCheckedAs(&masked_robust_input, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, 0.25, -9.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustIqrSliceWhereCheckedAs(&masked_robust_input, &masked_robust_output, &masked_robust_scratch, masked_robust_selected[0 .. masked_robust_input.len - 1], positiveF32, f64, 0.25, -9.0));
    var robust_mad_deviations = [_]f64{0} ** robust_input.len;
    try std.testing.expectEqual(robust_input.len, FV.standardizeRobustMadSliceAs(&robust_input, &robust_output, &robust_scratch, f64, &robust_mad_deviations, 0.0));
    try std.testing.expectApproxEqAbs(@as(f32, -2.0), robust_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), robust_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), robust_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), robust_output[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 97.0), robust_output[4], 0.00001);
    try std.testing.expectEqual(constant_norm.len, FV.standardizeRobustMadSliceAs(&constant_norm, &constant_out, &robust_scratch, f64, &robust_mad_deviations, 0.25));
    try std.testing.expectEqual([_]f32{ 0.25, 0.25, 0.25 }, constant_out);
    try std.testing.expectEqual(@as(usize, 0), FV.standardizeRobustMadSliceAs(&[_]f32{}, &robust_output, &robust_scratch, f64, &robust_mad_deviations, 0.0));
    try std.testing.expectEqual(@as(?usize, robust_input.len), FV.standardizeRobustMadSliceCheckedAs(&robust_input, &robust_output, &robust_scratch, f64, &robust_mad_deviations, 0.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustMadSliceCheckedAs(&robust_input, &robust_output, &robust_scratch, f64, robust_mad_deviations[0 .. robust_input.len - 1], 0.0));
    var row_robust_mad_output = [_]f32{0} ** row_robust_input.len;
    var row_robust_mad_deviations = [_]f64{0} ** 5;
    try std.testing.expectEqual(row_robust_input.len, FV.standardizeRobustMadRowsSliceAs(&row_robust_input, 5, &row_robust_mad_output, &row_robust_scratch, f64, &row_robust_mad_deviations, 0.25));
    try std.testing.expectApproxEqAbs(@as(f32, -2.0), row_robust_mad_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), row_robust_mad_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), row_robust_mad_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), row_robust_mad_output[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 97.0), row_robust_mad_output[4], 0.00001);
    try std.testing.expectEqual([_]f32{ 0.25, 0.25, 0.25, 0.25, 0.25 }, row_robust_mad_output[5..10].*);
    try std.testing.expectEqual(@as(?usize, row_robust_input.len), FV.standardizeRobustMadRowsSliceCheckedAs(&row_robust_input, 5, &row_robust_mad_output, &row_robust_scratch, f64, &row_robust_mad_deviations, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustMadRowsSliceCheckedAs(&row_robust_input, 5, row_robust_mad_output[0..9], &row_robust_scratch, f64, &row_robust_mad_deviations, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustMadRowsSliceCheckedAs(&row_robust_input, 5, &row_robust_mad_output, row_robust_scratch[0..4], f64, &row_robust_mad_deviations, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustMadRowsSliceCheckedAs(&row_robust_input, 5, &row_robust_mad_output, &row_robust_scratch, f64, row_robust_mad_deviations[0..4], 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.standardizeRobustMadRowsSliceCheckedAs(row_robust_input[0..9], 5, row_robust_mad_output[0..9], &row_robust_scratch, f64, &row_robust_mad_deviations, 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.standardizeRobustMadRowsSliceCheckedAs(&row_robust_input, 0, &row_robust_mad_output, &row_robust_scratch, f64, &row_robust_mad_deviations, 0.25));
    var masked_robust_mad_deviations = [_]f64{0} ** masked_robust_input.len;
    try std.testing.expectEqual(@as(usize, 4), FV.standardizeRobustMadSliceWhereAs(&masked_robust_input, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, &masked_robust_mad_deviations, 0.25, -9.0));
    try std.testing.expectEqual(@as(f32, -9.0), masked_robust_output[0]);
    try std.testing.expectApproxEqAbs(@as(f32, -1.5), masked_robust_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), masked_robust_output[2], 0.00001);
    try std.testing.expectEqual(@as(f32, -9.0), masked_robust_output[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), masked_robust_output[4], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 48.0), masked_robust_output[5], 0.00001);
    try std.testing.expectEqual(@as(usize, 0), FV.standardizeRobustMadSliceWhereAs(&[_]f32{ -3.0, -1.0 }, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, &masked_robust_mad_deviations, 0.25, -9.0));
    try std.testing.expectEqual(@as(?usize, 4), FV.standardizeRobustMadSliceWhereCheckedAs(&masked_robust_input, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, &masked_robust_mad_deviations, 0.25, -9.0));
    try std.testing.expectEqual(@as(?usize, null), FV.standardizeRobustMadSliceWhereCheckedAs(&masked_robust_input, &masked_robust_output, &masked_robust_scratch, &masked_robust_selected, positiveF32, f64, masked_robust_mad_deviations[0 .. masked_robust_input.len - 1], 0.25, -9.0));
    const norm_input = [_]f32{ 2.0, 4.0, 6.0, 10.0, 14.0 };
    var normalized = [_]f32{0} ** norm_input.len;
    try std.testing.expectEqual(norm_input.len, FV.normalizeMinMaxSlice(&norm_input, &normalized, 0.5));
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), normalized[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 / 12.0), normalized[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0 / 3.0), normalized[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0 / 3.0), normalized[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), normalized[4], 0.00001);
    try std.testing.expectEqual(@as(?usize, norm_input.len), FV.normalizeMinMaxSliceChecked(&norm_input, &normalized, 0.5));
    try std.testing.expectEqual(@as(?usize, null), FV.normalizeMinMaxSliceChecked(&norm_input, normalized[0..4], 0.5));
    try std.testing.expectEqual(constant_norm.len, FV.normalizeMinMaxSlice(&constant_norm, &constant_out, 0.5));
    try std.testing.expectEqual([_]f32{ 0.5, 0.5, 0.5 }, constant_out);
    try std.testing.expectEqual(@as(usize, 0), FV.normalizeMinMaxSlice(&[_]f32{}, &constant_out, 0.5));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeMinMaxSliceChecked(&[_]f32{}, constant_out[0..0], 0.5));
    const row_minmax_input = [_]f32{
        2.0, 4.0, 6.0,
        5.0, 5.0, 5.0,
    };
    var row_minmax_output = [_]f32{0} ** row_minmax_input.len;
    try std.testing.expectEqual(row_minmax_input.len, FV.normalizeMinMaxRowsSlice(&row_minmax_input, 3, &row_minmax_output, 0.25));
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), row_minmax_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), row_minmax_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), row_minmax_output[2], 0.00001);
    try std.testing.expectEqual(@as(f32, 0.25), row_minmax_output[3]);
    try std.testing.expectEqual(@as(f32, 0.25), row_minmax_output[4]);
    try std.testing.expectEqual(@as(f32, 0.25), row_minmax_output[5]);
    try std.testing.expectEqual(@as(?usize, row_minmax_input.len), FV.normalizeMinMaxRowsSliceChecked(&row_minmax_input, 3, &row_minmax_output, 0.25));
    try std.testing.expectEqual(@as(?usize, null), FV.normalizeMinMaxRowsSliceChecked(&row_minmax_input, 3, row_minmax_output[0..5], 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeMinMaxRowsSliceChecked(row_minmax_input[0..5], 3, row_minmax_output[0..5], 0.25));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeMinMaxRowsSliceChecked(&row_minmax_input, 0, &row_minmax_output, 0.25));
    const masked_norm_input = [_]f32{ -2.0, 1.0, 3.0, -4.0, 5.0 };
    var masked_norm_output = [_]f32{0} ** masked_norm_input.len;
    try std.testing.expectEqual(@as(usize, 3), FV.normalizeMinMaxSliceWhere(&masked_norm_input, &masked_norm_output, positiveF32, 0.5, -1.0));
    try std.testing.expectEqual(@as(f32, -1.0), masked_norm_output[0]);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), masked_norm_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), masked_norm_output[2], 0.00001);
    try std.testing.expectEqual(@as(f32, -1.0), masked_norm_output[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), masked_norm_output[4], 0.00001);
    try std.testing.expectEqual(@as(?usize, 3), FV.normalizeMinMaxSliceWhereChecked(&masked_norm_input, &masked_norm_output, positiveF32, 0.5, -1.0));
    try std.testing.expectEqual(@as(?usize, null), FV.normalizeMinMaxSliceWhereChecked(&masked_norm_input, masked_norm_output[0..4], positiveF32, 0.5, -1.0));
    var masked_constant_output = [_]f32{0} ** constant_norm.len;
    try std.testing.expectEqual(constant_norm.len, FV.normalizeMinMaxSliceWhere(&constant_norm, &masked_constant_output, positiveF32, 0.25, -1.0));
    try std.testing.expectEqual([_]f32{ 0.25, 0.25, 0.25 }, masked_constant_output);
    try std.testing.expectEqual(@as(usize, 0), FV.normalizeMinMaxSliceWhere(&[_]f32{ -3.0, -1.0 }, &masked_norm_output, positiveF32, 0.5, -1.0));
    try std.testing.expectEqual(@as(?usize, 0), FV.normalizeMinMaxSliceWhereChecked(&[_]f32{ -3.0, -1.0 }, masked_norm_output[0..2], positiveF32, 0.5, -1.0));
    const softmax_input = [_]f32{ 1.0, 2.0, 3.0 };
    var softmax_output = [_]f32{0} ** softmax_input.len;
    try std.testing.expectEqual(softmax_input.len, FV.softmaxSlice(&softmax_input, &softmax_output));
    try std.testing.expectApproxEqAbs(@as(f32, 0.09003057), softmax_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.24472848), softmax_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.66524094), softmax_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), softmax_output[0] + softmax_output[1] + softmax_output[2], 0.00001);
    try std.testing.expectEqual(@as(?usize, softmax_input.len), FV.softmaxSliceChecked(&softmax_input, &softmax_output));
    try std.testing.expectEqual(@as(?usize, null), FV.softmaxSliceChecked(&softmax_input, softmax_output[0..2]));
    const shifted_softmax = [_]f32{ 101.0, 102.0, 103.0 };
    var shifted_output = [_]f32{0} ** shifted_softmax.len;
    try std.testing.expectEqual(shifted_softmax.len, FV.softmaxSlice(&shifted_softmax, &shifted_output));
    try std.testing.expectApproxEqAbs(softmax_output[0], shifted_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(softmax_output[1], shifted_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(softmax_output[2], shifted_output[2], 0.00001);
    try std.testing.expectEqual(@as(usize, 0), FV.softmaxSlice(&[_]f32{}, &softmax_output));
    try std.testing.expectEqual(@as(?usize, 0), FV.softmaxSliceChecked(&[_]f32{}, softmax_output[0..0]));
    var log_softmax_output = [_]f32{0} ** softmax_input.len;
    try std.testing.expectEqual(softmax_input.len, FV.logSoftmaxSlice(&softmax_input, &log_softmax_output));
    try std.testing.expectApproxEqAbs(@log(softmax_output[0]), log_softmax_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@log(softmax_output[1]), log_softmax_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@log(softmax_output[2]), log_softmax_output[2], 0.00001);
    try std.testing.expectEqual(@as(?usize, softmax_input.len), FV.logSoftmaxSliceChecked(&softmax_input, &log_softmax_output));
    try std.testing.expectEqual(@as(?usize, null), FV.logSoftmaxSliceChecked(&softmax_input, log_softmax_output[0..2]));
    var shifted_log_softmax = [_]f32{0} ** shifted_softmax.len;
    try std.testing.expectEqual(shifted_softmax.len, FV.logSoftmaxSlice(&shifted_softmax, &shifted_log_softmax));
    try std.testing.expectApproxEqAbs(log_softmax_output[0], shifted_log_softmax[0], 0.00001);
    try std.testing.expectApproxEqAbs(log_softmax_output[1], shifted_log_softmax[1], 0.00001);
    try std.testing.expectApproxEqAbs(log_softmax_output[2], shifted_log_softmax[2], 0.00001);
    try std.testing.expectEqual(@as(usize, 0), FV.logSoftmaxSlice(&[_]f32{}, &log_softmax_output));
    try std.testing.expectEqual(@as(?usize, 0), FV.logSoftmaxSliceChecked(&[_]f32{}, log_softmax_output[0..0]));
    const target_probs = [_]f32{ 0.0, 0.0, 1.0 };
    try std.testing.expectApproxEqAbs(-@log(softmax_output[2]), FV.crossEntropySliceAs(&target_probs, &softmax_output, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(-@as(f64, @floatCast(log_softmax_output[2])), FV.softmaxCrossEntropyWithLogitsSliceAs(&target_probs, &softmax_input, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.crossEntropySliceAs(&[_]f32{}, &softmax_output, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.crossEntropySliceAs(&target_probs, &[_]f32{ 0.2, 0.0, 0.8 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.softmaxCrossEntropyWithLogitsSliceAs(&[_]f32{}, &softmax_input, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.softmaxCrossEntropyWithLogitsSliceAs(&[_]f32{ -1.0, 2.0 }, &softmax_input, f64));
    const p_dist = [_]f32{ 0.5, 0.5, 0.0 };
    const q_dist = [_]f32{ 0.25, 0.25, 0.5 };
    try std.testing.expectApproxEqAbs(@log(@as(f64, 2.0)), FV.klDivergenceSliceAs(&p_dist, &q_dist, f64).?, 0.00001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), FV.klDivergenceSliceAs(&q_dist, &q_dist, f64).?, 0.00001);
    try std.testing.expectEqual(@as(?f64, null), FV.klDivergenceSliceAs(&[_]f32{}, &q_dist, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.klDivergenceSliceAs(&p_dist, &[_]f32{ 0.25, 0.0, 0.5 }, f64));
    try std.testing.expectEqual(@as(?f64, null), FV.klDivergenceSliceAs(&[_]f32{ -0.1, 1.1 }, &[_]f32{ 0.5, 0.5 }, f64));
    const sigmoid_input = [_]f32{ -2.0, 0.0, 2.0, 100.0 };
    var sigmoid_output = [_]f32{0} ** sigmoid_input.len;
    try std.testing.expectEqual(sigmoid_input.len, FV.sigmoidSlice(&sigmoid_input, &sigmoid_output));
    try std.testing.expectApproxEqAbs(@as(f32, 0.11920292), sigmoid_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), sigmoid_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.88079708), sigmoid_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), sigmoid_output[3], 0.00001);
    try std.testing.expectEqual(@as(?usize, sigmoid_input.len), FV.sigmoidSliceChecked(&sigmoid_input, &sigmoid_output));
    try std.testing.expectEqual(@as(?usize, null), FV.sigmoidSliceChecked(&sigmoid_input, sigmoid_output[0..3]));
    try std.testing.expectEqual(@as(usize, 0), FV.sigmoidSlice(&[_]f32{}, &sigmoid_output));
    try std.testing.expectEqual(@as(?usize, 0), FV.sigmoidSliceChecked(&[_]f32{}, sigmoid_output[0..0]));
    const row_sigmoid_input = [_]f32{
        -2.0,   0.0, 2.0,
        -100.0, 1.0, 100.0,
    };
    var row_sigmoid_output = [_]f32{0} ** row_sigmoid_input.len;
    try std.testing.expectEqual(row_sigmoid_input.len, FV.sigmoidRowsSlice(&row_sigmoid_input, 3, &row_sigmoid_output));
    try std.testing.expectApproxEqAbs(@as(f32, 0.11920292), row_sigmoid_output[0], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), row_sigmoid_output[1], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.88079708), row_sigmoid_output[2], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), row_sigmoid_output[3], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7310586), row_sigmoid_output[4], 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), row_sigmoid_output[5], 0.00001);
    try std.testing.expectEqual(@as(?usize, row_sigmoid_input.len), FV.sigmoidRowsSliceChecked(&row_sigmoid_input, 3, &row_sigmoid_output));
    try std.testing.expectEqual(@as(?usize, null), FV.sigmoidRowsSliceChecked(&row_sigmoid_input, 3, row_sigmoid_output[0..5]));
    try std.testing.expectEqual(@as(?usize, 0), FV.sigmoidRowsSliceChecked(row_sigmoid_input[0..5], 3, row_sigmoid_output[0..5]));
    try std.testing.expectEqual(@as(?usize, 0), FV.sigmoidRowsSliceChecked(&row_sigmoid_input, 0, &row_sigmoid_output));
}

test "masks select bits and compression" {
    const V = Fixed(i32, 128);
    const values = V.fromArray(.{ 4, -2, 7, -9 });
    const positive = values.gt(V.zero());

    try std.testing.expect(positive.any());
    try std.testing.expect(!positive.all());
    try std.testing.expectEqual(@as(V.MaskType.Count, 2), positive.count());
    try std.testing.expectEqual(@as(V.MaskType.Bits, 0b0101), positive.toBits());
    try std.testing.expectEqual([4]bool{ true, false, true, false }, V.MaskType.fromBits(0b0101).toArray());
    const positive_indexes = positive.toIndexes();
    try std.testing.expectEqual(@as(V.MaskType.Count, 2), positive_indexes.count);
    try std.testing.expectEqual(@as(V.MaskType.Index, 0), positive_indexes.indexes[0]);
    try std.testing.expectEqual(@as(V.MaskType.Index, 2), positive_indexes.indexes[1]);
    var stored_indexes = [_]V.MaskType.Index{0} ** V.lane_count;
    try std.testing.expectEqual(@as(V.MaskType.Count, 2), positive.storeIndexes(&stored_indexes));
    try std.testing.expectEqual([2]V.MaskType.Index{ 0, 2 }, stored_indexes[0..2].*);

    const selected = V.blend(positive, values, V.splat(0));
    try std.testing.expectEqual([4]i32{ 4, 0, 7, 0 }, selected.toArray());
    try std.testing.expectEqual([4]i32{ 14, -1, 17, -1 }, values.addWhere(positive, V.splat(10), V.splat(-1)).toArray());
    try std.testing.expectEqual([4]i32{ 8, -1, 14, -1 }, values.mulWhere(positive, V.splat(2), V.splat(-1)).toArray());

    const compressed = values.compress(positive, -1);
    try std.testing.expectEqual(@as(usize, 2), compressed.count);
    try std.testing.expectEqual([4]i32{ 4, 7, -1, -1 }, compressed.vector.toArray());

    var dense = [_]i32{ 0, 0, 0, 0 };
    const written = values.compressStore(positive, &dense);
    try std.testing.expectEqual(@as(usize, 2), written);
    try std.testing.expectEqual([4]i32{ 4, 7, 0, 0 }, dense);
}

test "mask boolean utilities and masked load" {
    const V = Fixed(i16, 128);
    const M = V.MaskType;
    const a = M.fromArray(.{ true, false, true, false, false, true, true, false });
    const b = M.fromArray(.{ true, true, false, false, true, true, false, false });

    try std.testing.expectEqual([8]bool{ false, true, false, true, true, false, false, true }, a.not().toArray());
    try std.testing.expectEqual([8]bool{ true, false, false, false, false, true, false, false }, a.bitAnd(b).toArray());
    try std.testing.expectEqual([8]bool{ true, true, true, false, true, true, true, false }, a.bitOr(b).toArray());
    try std.testing.expectEqual([8]bool{ false, true, true, false, true, false, true, false }, a.bitXor(b).toArray());
    try std.testing.expectEqual(@as(?M.Index, 0), a.firstTrue());
    try std.testing.expectEqual(@as(?M.Index, 6), a.lastTrue());
    try std.testing.expectEqual(@as(?M.Index, 1), a.firstFalse());
    try std.testing.expectEqual(@as(?M.Index, 7), a.lastFalse());
    try std.testing.expectEqual(@as(M.Count, 4), a.countFalse());
    try std.testing.expectEqual(@as(M.Count, 1), a.leadingTrue());
    try std.testing.expectEqual(@as(M.Count, 0), a.trailingTrue());
    try std.testing.expectEqual(@as(M.Count, 0), a.leadingFalse());
    try std.testing.expectEqual(@as(M.Count, 1), a.trailingFalse());
    try std.testing.expect(!a.none());
    try std.testing.expect(M.allTrue().all());
    try std.testing.expect(M.allFalse().none());

    const source = [_]i16{ 1, 2, 3, 4, 5, 6, 7, 8 };
    try std.testing.expectEqual([8]i16{ 1, -1, 3, -1, -1, 6, 7, -1 }, V.maskedLoad(&source, a, -1).toArray());
}

test "integer variants reductions and clamp" {
    const U8 = Fixed(u8, 128);
    const hi = U8.splat(250);
    const ten = U8.splat(10);
    try std.testing.expectEqual([_]u8{4} ** 16, hi.addWrap(ten).toArray());
    try std.testing.expectEqual([_]u8{255} ** 16, hi.addSat(ten).toArray());
    try std.testing.expectEqual([_]u8{251} ** 16, U8.splat(5).subWrap(ten).toArray());
    try std.testing.expectEqual([_]u8{0} ** 16, U8.splat(5).subSat(ten).toArray());
    const alt_mask = U8.MaskType.fromArray(.{ true, false, true, false, true, false, true, false, true, false, true, false, true, false, true, false });
    try std.testing.expectEqual([16]u8{ 255, 1, 255, 1, 255, 1, 255, 1, 255, 1, 255, 1, 255, 1, 255, 1 }, hi.addSatWhere(alt_mask, ten, U8.splat(1)).toArray());
    try std.testing.expectEqual([16]u8{ 4, 1, 4, 1, 4, 1, 4, 1, 4, 1, 4, 1, 4, 1, 4, 1 }, hi.addWrapWhere(alt_mask, ten, U8.splat(1)).toArray());

    const I = Fixed(i32, 128);
    const nums = I.fromArray(.{ 7, -7, 9, -9 });
    const denoms = I.fromArray(.{ 2, 2, -2, -2 });
    try std.testing.expectEqual([4]i32{ 3, -3, -4, 4 }, nums.div(denoms).toArray());
    try std.testing.expectEqual([4]i32{ 3, -3, 4, -4 }, nums.divScalar(2).toArray());
    try std.testing.expectEqual([4]i32{ 5, -5, 5, -5 }, nums.clamp(I.splat(-5), I.splat(5)).toArray());

    const product = I.fromArray(.{ 2, 3, 4, 5 });
    try std.testing.expectEqual(@as(i32, 120), product.reduceMul());

    const Bits = Fixed(u32, 128);
    const lhs = Bits.fromArray(.{ 0b1100, 0b1010, 0b1111, 0b0000 });
    const rhs = Bits.fromArray(.{ 0b1010, 0b0110, 0b0101, 0b1111 });
    try std.testing.expectEqual([4]u32{ 0b1000, 0b0010, 0b0101, 0b0000 }, lhs.bitAnd(rhs).toArray());
    try std.testing.expectEqual([4]u32{ 0b1110, 0b1110, 0b1111, 0b1111 }, lhs.bitOr(rhs).toArray());
    try std.testing.expectEqual([4]u32{ 0b0110, 0b1100, 0b1010, 0b1111 }, lhs.bitXor(rhs).toArray());
    try std.testing.expectEqual([4]u32{ ~@as(u32, 0b1100), ~@as(u32, 0b1010), ~@as(u32, 0b1111), ~@as(u32, 0) }, lhs.bitNot().toArray());
    try std.testing.expectEqual([4]u32{ 0b110000, 0b101000, 0b111100, 0 }, lhs.bitShiftLeft(2).toArray());
    try std.testing.expectEqual([4]u32{ 0b0011, 0b0010, 0b0011, 0 }, lhs.bitShiftRight(2).toArray());
    try std.testing.expectEqual([4]u32{ 0b1100, 0b10100, 0b111100, 0 }, lhs.bitShiftLeftEach(@Vector(4, std.math.Log2Int(u32)){ 0, 1, 2, 3 }).toArray());
    try std.testing.expectEqual([4]u32{ 0b1100, 0b0101, 0b0011, 0 }, lhs.bitShiftRightEach(@Vector(4, std.math.Log2Int(u32)){ 0, 1, 2, 3 }).toArray());
    const bytes = Fixed(u8, 32).fromArray(.{ 0b0000_0001, 0b1000_0000, 0b1010_0101, 0b0000_1111 });
    try std.testing.expectEqual([4]u8{ 0b0000_0010, 0b0000_0001, 0b0100_1011, 0b0001_1110 }, bytes.bitRotateLeft(1).toArray());
    try std.testing.expectEqual([4]u8{ 0b1000_0000, 0b0100_0000, 0b1101_0010, 0b1000_0111 }, bytes.bitRotateRight(1).toArray());
    try std.testing.expectEqual([4]u8{ 0b0000_0010, 0b0000_0001, 0b1010_0101, 0b1111_0000 }, bytes.bitRotateLeft(@Vector(4, u3){ 1, 1, 0, 4 }).toArray());
    try std.testing.expectEqual([4]u4{ 1, 1, 4, 4 }, bytes.popCount().toArray());
    try std.testing.expectEqual([4]u4{ 7, 0, 0, 4 }, bytes.countLeadingZeros().toArray());
    try std.testing.expectEqual([4]u4{ 0, 7, 0, 0 }, bytes.countTrailingZeros().toArray());
    try std.testing.expectEqual(@as(u32, 0), lhs.reduceAnd());
    try std.testing.expectEqual(@as(u32, 0b1111), lhs.reduceOr());
    try std.testing.expectEqual(@as(u32, 0b1001), lhs.reduceXor());

    const u8_lhs = U8.fromArray(.{ 0, 255, 10, 200, 1, 2, 3, 4, 250, 100, 50, 30, 90, 80, 70, 60 });
    const u8_rhs = U8.fromArray(.{ 255, 0, 20, 100, 4, 3, 2, 1, 10, 100, 60, 20, 80, 90, 40, 90 });
    try std.testing.expectEqual([16]u16{ 255, 255, 10, 100, 3, 1, 1, 3, 240, 0, 10, 10, 10, 10, 30, 30 }, u8_lhs.absDiffAs(u8_rhs, u16).toArray());
}

test "shuffle families" {
    const V = Fixed(u32, 128);
    const a = V.fromArray(.{ 10, 20, 30, 40 });
    const b = V.fromArray(.{ 1, 2, 3, 4 });

    try std.testing.expectEqual([4]u32{ 40, 30, 20, 10 }, a.reverse().toArray());
    try std.testing.expectEqual([4]u32{ 30, 40, 0, 0 }, a.shiftLeft(2, 0).toArray());
    try std.testing.expectEqual([4]u32{ 0, 0, 10, 20 }, a.shiftRight(2, 0).toArray());
    try std.testing.expectEqual([4]u32{ 20, 30, 40, 10 }, a.rotateLeft(1).toArray());
    try std.testing.expectEqual([4]u32{ 10, 1, 20, 2 }, V.interleaveLower(a, b).toArray());
    try std.testing.expectEqual([4]u32{ 30, 3, 40, 4 }, V.interleaveUpper(a, b).toArray());
    try std.testing.expectEqual([2]u32{ 10, 20 }, V.interleaveLower(a, b).unzipEven().toArray());
    try std.testing.expectEqual([2]u32{ 1, 2 }, V.interleaveLower(a, b).unzipOdd().toArray());
    const unzipped = V.interleaveUpper(a, b).unzip();
    try std.testing.expectEqual([2]u32{ 30, 40 }, unzipped.even.toArray());
    try std.testing.expectEqual([2]u32{ 3, 4 }, unzipped.odd.toArray());
    try std.testing.expectEqual([8]u32{ 10, 20, 30, 40, 1, 2, 3, 4 }, a.join(b).toArray());
    try std.testing.expectEqual([2]u32{ 30, 40 }, a.upperHalf().toArray());
    try std.testing.expectEqual([2]u32{ 10, 20 }, a.lowerHalf().toArray());
    try std.testing.expectEqual([4]u32{ 40, 10, 30, 20 }, a.swizzle(.{ 3, 0, 2, 1 }).toArray());
    try std.testing.expectEqual([4]u32{ 30, 10, 40, 20 }, a.tableLookup(@Vector(4, usize){ 2, 0, 3, 1 }, 0).toArray());
    try std.testing.expectEqual([4]u32{ 20, 1, 3, 99 }, V.tableLookup2(a, b, @Vector(4, usize){ 1, 4, 6, 9 }, 99).toArray());
    const c = V.fromArray(.{ 100, 200, 300, 400 });
    const d = V.fromArray(.{ 11, 22, 33, 44 });
    try std.testing.expectEqual([4]u32{ 10, 3, 300, 44 }, V.tableLookup4(a, b, c, d, @Vector(4, usize){ 0, 6, 10, 15 }, 99).toArray());
}

test "byte table lookup" {
    const V = Fixed(u8, 128);
    const table = [_]u8{ 9, 8, 7, 6, 5, 4, 3, 2 };
    const indexes = @Vector(16, usize){ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 1, 3, 5, 7, 0, 6 };
    try std.testing.expectEqual([16]u8{ 9, 8, 7, 6, 5, 4, 3, 2, 255, 255, 8, 6, 4, 2, 9, 3 }, V.tableLookupBytes(table.len, &table, indexes, 255).toArray());
}

test "typed table lookup from arbitrary-size table" {
    const V = Fixed(i16, 128);
    const table = [_]i16{ -5, 10, 20, 30, 40, 50 };
    const indexes = @Vector(8, usize){ 0, 5, 2, 9, 4, 1, 6, 3 };
    try std.testing.expectEqual([8]i16{ -5, 50, 20, -1, 40, 10, -1, 30 }, V.tableLookupFrom(table.len, &table, indexes, -1).toArray());
}

test "gather scatter cast and dot" {
    const I = Fixed(i32, 128);
    const source = [_]i32{ 9, 8, 7, 6, 5, 4 };
    const gathered = I.gather(&source, @Vector(4, usize){ 5, 3, 1, 0 });
    try std.testing.expectEqual([4]i32{ 4, 6, 8, 9 }, gathered.toArray());
    const gather_mask = I.MaskType.fromArray(.{ true, false, true, false });
    const masked_gathered = I.maskedGather(&source, @Vector(4, usize){ 5, 999, 1, 999 }, gather_mask, -1);
    try std.testing.expectEqual([4]i32{ 4, -1, 8, -1 }, masked_gathered.toArray());
    const strided_source = [_]i32{ 10, 0, 20, 0, 30, 0, 40, 0, 50, 0, 60, 0 };
    try std.testing.expectEqual([4]i32{ 10, 30, 50, 60 }, I.gatherScaled(&strided_source, @Vector(4, usize){ 0, 2, 4, 5 }, 2).toArray());
    try std.testing.expectEqual([4]i32{ 10, -1, 50, -1 }, I.maskedGatherScaled(&strided_source, @Vector(4, usize){ 0, 999, 4, 999 }, 2, gather_mask, -1).toArray());

    var scattered = [_]i32{ 0, 0, 0, 0, 0, 0 };
    gathered.scatter(&scattered, @Vector(4, usize){ 0, 2, 4, 5 });
    try std.testing.expectEqual([6]i32{ 4, 0, 6, 0, 8, 9 }, scattered);
    masked_gathered.maskedScatter(&scattered, @Vector(4, usize){ 1, 999, 3, 999 }, gather_mask);
    try std.testing.expectEqual([6]i32{ 4, 4, 6, 8, 8, 9 }, scattered);
    var scaled_scattered = [_]i32{0} ** 12;
    gathered.scatterScaled(&scaled_scattered, @Vector(4, usize){ 0, 2, 4, 5 }, 2);
    try std.testing.expectEqual([12]i32{ 4, 0, 0, 0, 6, 0, 0, 0, 8, 0, 9, 0 }, scaled_scattered);
    masked_gathered.maskedScatterScaled(&scaled_scattered, @Vector(4, usize){ 1, 999, 3, 999 }, 2, gather_mask);
    try std.testing.expectEqual([12]i32{ 4, 0, 4, 0, 6, 0, 8, 0, 8, 0, 9, 0 }, scaled_scattered);

    const F = Fixed(f32, 128);
    const x = F.fromArray(.{ 1.0, 2.0, 3.0, 4.0 });
    const y = F.fromArray(.{ 10.0, 20.0, 30.0, 40.0 });
    try std.testing.expectEqual(@as(f32, 300.0), x.dot(y));
    try std.testing.expectEqual([4]i32{ 1, 2, 3, 4 }, x.cast(i32).toArray());

    const bits = x.bitCast(u32);
    try std.testing.expectEqual(@as(usize, 4), bits.toArray().len);

    const small = Fixed(u16, 128).fromArray(.{ 1, 2, 3, 4, 5, 6, 7, 8 });
    try std.testing.expectEqual([8]u32{ 1, 2, 3, 4, 5, 6, 7, 8 }, small.widen(u32).toArray());
    try std.testing.expectEqual([8]u8{ 1, 2, 3, 4, 5, 6, 7, 8 }, small.narrow(u8).toArray());
    try std.testing.expectEqual([8]u8{ 1, 2, 3, 4, 5, 6, 7, 8 }, small.narrowSat(u8).toArray());
    try std.testing.expectEqual([4]u32{ 1, 2, 3, 4 }, small.promoteLower(u32).toArray());
    try std.testing.expectEqual([4]u32{ 5, 6, 7, 8 }, small.promoteUpper(u32).toArray());

    const wide_unsigned = Fixed(u16, 128).fromArray(.{ 0, 1, 255, 256, 500, 1000, 65535, 42 });
    try std.testing.expectEqual([8]u8{ 0, 1, 255, 0, 244, 232, 255, 42 }, wide_unsigned.narrowWrap(u8).toArray());
    try std.testing.expectEqual([8]u8{ 0, 1, 255, 255, 255, 255, 255, 42 }, wide_unsigned.narrowSat(u8).toArray());

    const wide_signed = Fixed(i16, 128).fromArray(.{ -200, -129, -128, -1, 0, 127, 128, 300 });
    try std.testing.expectEqual([8]u8{ 56, 127, 128, 255, 0, 127, 128, 44 }, wide_signed.narrowWrap(u8).toArray());
    try std.testing.expectEqual([8]i8{ 56, 127, -128, -1, 0, 127, -128, 44 }, wide_signed.narrowWrap(i8).toArray());
    try std.testing.expectEqual([8]i8{ -128, -128, -128, -1, 0, 127, 127, 127 }, wide_signed.narrowSat(i8).toArray());
    try std.testing.expectEqual([8]u8{ 0, 0, 0, 0, 0, 127, 128, 255 }, wide_signed.narrowSat(u8).toArray());

    const Dst = Fixed(u8, 64);
    const Half = Fixed(u16, 64);
    const lo_safe = Half.fromArray(.{ 0, 1, 2, 3 });
    const hi_safe = Half.fromArray(.{ 4, 5, 6, 7 });
    try std.testing.expectEqual([8]u8{ 0, 1, 2, 3, 4, 5, 6, 7 }, Dst.narrowPair(u16, lo_safe, hi_safe).toArray());

    const lo = Half.fromArray(.{ 0, 1, 255, 256 });
    const hi = Half.fromArray(.{ 500, 1000, 65535, 42 });
    try std.testing.expectEqual([8]u8{ 0, 1, 255, 0, 244, 232, 255, 42 }, Dst.narrowPairWrap(u16, lo, hi).toArray());
    try std.testing.expectEqual([8]u8{ 0, 1, 255, 255, 255, 255, 255, 42 }, Dst.narrowPairSat(u16, lo, hi).toArray());
}

test "floating special math" {
    const V = Fixed(f32, 128);
    const values = V.fromArray(.{ 1.0, 2.25, 4.0, 9.0 });
    try std.testing.expectEqual([4]f32{ 1.0, 1.5, 2.0, 3.0 }, values.sqrt().toArray());
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), values.reciprocal().lane(2), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0 / 3.0), values.rsqrt().lane(3), 0.00001);

    const angles = V.fromArray(.{ 0.0, std.math.pi / 2.0, std.math.pi, 3.0 * std.math.pi / 2.0 });
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), angles.sin().lane(0), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), angles.sin().lane(1), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), angles.cos().lane(2), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), angles.cos().lane(3), 0.00001);

    const growth = V.fromArray(.{ 1.0, 2.0, 4.0, 10.0 });
    try std.testing.expectApproxEqAbs(@as(f32, std.math.e), growth.exp().lane(0), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), growth.exp2().lane(1), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, @log(@as(f32, 4.0))), growth.log().lane(2), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), growth.log2().lane(2), 0.00001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), growth.log10().lane(3), 0.00001);

    const mixed = V.fromArray(.{ 1.25, -1.25, 1.75, -1.75 });
    try std.testing.expectEqual([4]f32{ 1.0, -2.0, 1.0, -2.0 }, mixed.floor().toArray());
    try std.testing.expectEqual([4]f32{ 2.0, -1.0, 2.0, -1.0 }, mixed.ceil().toArray());
    try std.testing.expectEqual([4]f32{ 1.0, -1.0, 1.0, -1.0 }, mixed.trunc().toArray());
    try std.testing.expectEqual([4]f32{ 1.0, -1.0, 2.0, -2.0 }, mixed.round().toArray());
}

test "f16 lane support" {
    const H = Fixed(f16, 128);
    const a = H.fromArray(.{ 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0 });
    const b = H.splat(0.5);
    const c = a.mul(b).add(H.splat(1.0));
    try std.testing.expectEqual([8]f16{ 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0 }, c.toArray());
    try std.testing.expectEqual([8]f32{ 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0 }, c.cast(f32).toArray());
    try std.testing.expectEqual([8]bool{ false, false, false, false, true, true, true, true }, c.gt(H.splat(3.0)).toArray());
}

test "bf16 storage vector conversions" {
    const one = Bf16.fromF32(1.0);
    try std.testing.expectEqual(@as(u16, 0x3f80), one.toBits());
    try std.testing.expectEqual(@as(f32, 1.0), one.toF32());

    const B = Bf16x(4);
    const values = B.fromF32Array(.{ 1.0, 1.5, -2.0, 3.25 });
    try std.testing.expectEqual([4]u16{ 0x3f80, 0x3fc0, 0xc000, 0x4050 }, values.raw);
    try std.testing.expectEqual([4]f32{ 1.0, 1.5, -2.0, 3.25 }, values.toF32Array());

    const doubled = B.fromF32Vec(values.toF32Vec().mul(B.F32.splat(2.0)));
    try std.testing.expectEqual([4]f32{ 2.0, 3.0, -4.0, 6.5 }, doubled.toF32Array());

    var stored = [_]Bf16{Bf16.fromF32(0)} ** 4;
    doubled.store(&stored);
    try std.testing.expectEqual(@as(u16, 0x40d0), stored[3].toBits());
    try std.testing.expectEqual([4]f32{ 2.0, 3.0, -4.0, 6.5 }, B.load(&stored).toF32Array());
}

test "expand inverse of compress" {
    const V = Fixed(i32, 128);
    const values = V.fromArray(.{ 4, -2, 7, -9 });
    const mask = V.MaskType.fromArray(.{ true, false, true, false });

    const compressed = values.compress(mask, -1);
    try std.testing.expectEqual([4]i32{ 4, 7, -1, -1 }, compressed.vector.toArray());
    try std.testing.expectEqual([4]i32{ 4, 0, 7, 0 }, compressed.vector.expand(mask, 0).toArray());
    try std.testing.expectEqual([4]i32{ 4, 0, 7, 0 }, V.expandLoad(&.{ 4, 7 }, mask, 0).toArray());
}

test "partial load store and prefix" {
    const V = Fixed(u16, 128);
    const partial = V.loadPartial(&.{ 3, 4, 5 }, 99);
    try std.testing.expectEqual([8]u16{ 3, 4, 5, 99, 99, 99, 99, 99 }, partial.toArray());

    var out = [_]u16{0} ** 3;
    partial.storePartial(&out);
    try std.testing.expectEqual([3]u16{ 3, 4, 5 }, out);

    try std.testing.expectEqual([8]u16{ 3, 4, 5, 99, 99, 99, 99, 99 }, V.loadN(&.{ 3, 4, 5 }, 3, 99).toArray());
    var out_n = [_]u16{0} ** 4;
    partial.storeN(&out_n, 2);
    try std.testing.expectEqual([4]u16{ 3, 4, 0, 0 }, out_n);

    const mask = V.MaskType.fromArray(.{ true, true, false, false, false, false, false, false });
    try std.testing.expectEqual([8]u16{ 11, 12, 99, 99, 99, 99, 99, 99 }, V.maskedLoadSafe(&.{ 11, 12 }, mask, 99).toArray());

    var masked_out = [_]u16{ 100, 100, 100, 100, 100, 100, 100, 100 };
    partial.maskedStore(&masked_out, V.MaskType.fromArray(.{ true, false, true, false, false, false, false, true }));
    try std.testing.expectEqual([8]u16{ 3, 100, 5, 100, 100, 100, 100, 99 }, masked_out);

    const ones = V.splat(1);
    try std.testing.expectEqual([8]u16{ 1, 2, 3, 4, 5, 6, 7, 8 }, ones.prefixAdd().toArray());
}

test "lane helpers pointer io and prefix extrema" {
    const V = Fixed(i32, 128);
    var input = [_]i32{ 1, 2, 3, 4 };
    const v = V.loadPtr(&input);
    try std.testing.expectEqual(@as(i32, 3), v.lane(2));
    try std.testing.expectEqual(@as(i32, 4), v.extractRuntime(3));

    const replaced = v.replaceLane(1, 20);
    var out = [_]i32{0} ** 4;
    replaced.storePtr(&out);
    try std.testing.expectEqual([4]i32{ 1, 20, 3, 4 }, out);

    var aligned_input: [4]i32 align(@alignOf(V.Raw)) = .{ 5, 6, 7, 8 };
    const aligned = V.loadAligned(&aligned_input);
    try std.testing.expectEqual([4]i32{ 5, 6, 7, 8 }, aligned.toArray());
    var aligned_out: [4]i32 align(@alignOf(V.Raw)) = .{ 0, 0, 0, 0 };
    aligned.addScalar(1).storeAligned(&aligned_out);
    try std.testing.expectEqual([4]i32{ 6, 7, 8, 9 }, aligned_out);

    var streaming_out = [_]i32{0} ** 4;
    aligned.addScalar(2).storeStreaming(&streaming_out);
    try std.testing.expectEqual([4]i32{ 7, 8, 9, 10 }, streaming_out);
    aligned.addScalar(3).storeAlignedStreaming(&aligned_out);
    try std.testing.expectEqual([4]i32{ 8, 9, 10, 11 }, aligned_out);

    prefetch(&aligned_input, .{});
    V.prefetch(&aligned_input, .{ .rw = .read, .locality = 3 });
    V.prefetchPtr(&aligned_input, .{ .rw = .read, .locality = 2 });

    const extrema = V.fromArray(.{ 5, 3, 7, 2 });
    try std.testing.expectEqual([4]i32{ 5, 3, 3, 2 }, extrema.prefixMin().toArray());
    try std.testing.expectEqual([4]i32{ 5, 5, 7, 7 }, extrema.prefixMax().toArray());

    const B = Fixed(u8, 32);
    const bits = B.fromArray(.{ 0b1111, 0b1100, 0b1010, 0b0110 });
    try std.testing.expectEqual([4]u8{ 0b1111, 0b1100, 0b1000, 0b0000 }, bits.prefixAnd().toArray());
    try std.testing.expectEqual([4]u8{ 0b1111, 0b1111, 0b1111, 0b1111 }, bits.prefixOr().toArray());
    try std.testing.expectEqual([4]u8{ 0b1111, 0b0011, 0b1001, 0b1111 }, bits.prefixXor().toArray());
}
