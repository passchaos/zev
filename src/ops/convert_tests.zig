const std = @import("std");
const testing = std.testing;
const zev = @import("../root.zig");

fn scalarFloatToIntSat(comptime F: type, comptime U: type, v: F) U {
    if (std.math.isNan(v)) return 0;
    const min_i = std.math.minInt(U);
    const max_i = std.math.maxInt(U);
    const lo: F = @floatFromInt(min_i);
    if (v <= lo) return min_i;
    const upper_pow2: F = switch (U) {
        u64 => 0x1p64,
        i64 => 0x1p63,
        u32 => 0x1p32,
        i32 => 0x1p31,
        u16 => 65536.0,
        i16 => 32768.0,
        u8 => 256.0,
        i8 => 128.0,
        else => unreachable,
    };
    if (v >= upper_pow2) return max_i;
    if (U != u64 and U != i64 and !(F == f32 and (U == u32 or U == i32))) {
        const hi: F = @floatFromInt(max_i);
        if (v >= hi) return max_i;
    }
    return @intFromFloat(v);
}

fn checkFloatToIntSatWidth(comptime F: type, comptime U: type, comptime N: usize, vals: []const F) !void {
    const D = zev.Block(F, .{ .fixed = N });
    var i: usize = 0;
    while (i < vals.len) : (i += N) {
        var in: [N]F = undefined;
        for (0..N) |j| in[j] = vals[(i + j) % vals.len];
        const out: [N]U = D.floatToIntSat(U, in);
        for (0..N) |j| {
            try testing.expectEqual(scalarFloatToIntSat(F, U, in[j]), out[j]);
        }
    }
}

fn checkIntToFloatWidth(comptime T: type, comptime F: type, comptime N: usize, vals: []const T) !void {
    const D = zev.Block(T, .{ .fixed = N });
    const FB = @Int(.unsigned, @bitSizeOf(F));
    var i: usize = 0;
    while (i < vals.len) : (i += N) {
        var in: [N]T = undefined;
        for (0..N) |j| in[j] = vals[(i + j) % vals.len];
        const out: [N]F = D.intToFloat(F, in);
        for (0..N) |j| {
            const exp: F = @floatFromInt(in[j]);
            try testing.expectEqual(@as(FB, @bitCast(exp)), @as(FB, @bitCast(out[j])));
        }
    }
}

test "floatToIntSat f32 exactness across all targets and widths" {
    const vals = [_]f32{
        @bitCast(@as(u32, 0x7FC0_0000)), // +qNaN
        @bitCast(@as(u32, 0xFFC0_0000)), // -qNaN
        @bitCast(@as(u32, 0x7F80_0001)), // +sNaN
        @bitCast(@as(u32, 0xFF80_0001)), // -sNaN
        @bitCast(@as(u32, 0x7FFF_FFFF)), // payload NaN
        @bitCast(@as(u32, 0xFFFF_FFFF)), // -payload NaN
        std.math.inf(f32),
        -std.math.inf(f32),
        0.0,
        -0.0,
        @bitCast(@as(u32, 1)), // min subnormal
        @bitCast(@as(u32, 0x8000_0001)), // -min subnormal
        @bitCast(@as(u32, 0x007F_FFFF)), // max subnormal
        -0.5,
        0.5,
        -0.99999994,
        0.99999994,
        -1.0,
        1.0,
        -1.9999999,
        1.9999999,
        -129.0,
        -128.5,
        -128.0,
        -127.0,
        127.0,
        127.5,
        128.0,
        255.0,
        255.5,
        256.0,
        -32769.0,
        -32768.0,
        -32767.0,
        32767.0,
        32768.0,
        65535.0,
        65536.0,
        -0x1p31,
        @bitCast(@as(u32, 0xCEFF_FFFF)), // nextafter(-2^31, 0)
        @bitCast(@as(u32, 0xCF00_0001)), // nextafter(-2^31, -inf)
        0x1p31,
        @bitCast(@as(u32, 0x4EFF_FFFF)), // nextafter(2^31, 0)
        0x1p32,
        @bitCast(@as(u32, 0x4F7F_FFFF)), // nextafter(2^32, 0)
        -0x1p63,
        @bitCast(@as(u32, 0xDEFF_FFFF)), // nextafter(-2^63, 0)
        @bitCast(@as(u32, 0xDF00_0001)), // nextafter(-2^63, -inf)
        0x1p63,
        @bitCast(@as(u32, 0x5EFF_FFFF)), // nextafter(2^63, 0)
        0x1p64,
        @bitCast(@as(u32, 0x5F7F_FFFF)), // nextafter(2^64, 0)
        -0x1p100,
        0x1p100,
    };
    const targets = .{ u8, i8, u16, i16, u32, i32, u64, i64 };
    inline for (targets) |U| {
        inline for (.{ 2, 4, 8, 16, 32 }) |N| {
            try checkFloatToIntSatWidth(f32, U, N, &vals);
        }
    }
}

test "floatToIntSat f64 exactness across all targets and widths" {
    const vals = [_]f64{
        @bitCast(@as(u64, 0x7FF8_0000_0000_0000)), // +qNaN
        @bitCast(@as(u64, 0xFFF8_0000_0000_0000)), // -qNaN
        @bitCast(@as(u64, 0x7FF0_0000_0000_0001)), // +sNaN
        @bitCast(@as(u64, 0xFFF0_0000_0000_0001)), // -sNaN
        @bitCast(@as(u64, 0x7FFF_1234_5678_9ABC)), // payload NaN
        @bitCast(@as(u64, 0xFFFF_1234_5678_9ABC)), // -payload NaN
        std.math.inf(f64),
        -std.math.inf(f64),
        0.0,
        -0.0,
        @bitCast(@as(u64, 1)),
        @bitCast(@as(u64, 0x8000_0000_0000_0001)),
        @bitCast(@as(u64, 0x000F_FFFF_FFFF_FFFF)),
        -0.5,
        0.5,
        -0.9999999999999999,
        0.9999999999999999,
        -1.0,
        1.0,
        -1.9999999999999998,
        1.9999999999999998,
        -129.0,
        -128.5,
        -128.0,
        127.0,
        127.999,
        128.0,
        255.0,
        255.999,
        256.0,
        -32769.0,
        -32768.0,
        32767.0,
        32768.0,
        65535.0,
        65536.0,
        -0x1p31 - 1.0,
        -0x1p31,
        0x1p31 - 1.0,
        0x1p31,
        4294967295.0,
        4294967296.0,
        -0x1p52,
        0x1p52,
        -0x1p53,
        0x1p53,
        -0x1p63,
        @bitCast(@as(u64, 0xC3DF_FFFF_FFFF_FFFF)), // nextafter(-2^63, 0)
        @bitCast(@as(u64, 0xC3E0_0000_0000_0001)), // nextafter(-2^63, -inf)
        0x1p63,
        @bitCast(@as(u64, 0x43DF_FFFF_FFFF_FFFF)), // nextafter(2^63, 0)
        0x1p64,
        @bitCast(@as(u64, 0x43EF_FFFF_FFFF_FFFF)), // nextafter(2^64, 0)
        -0x1p100,
        0x1p100,
    };
    const targets = .{ u8, i8, u16, i16, u32, i32, u64, i64 };
    inline for (targets) |U| {
        inline for (.{ 2, 4, 8, 16 }) |N| {
            try checkFloatToIntSatWidth(f64, U, N, &vals);
        }
    }
}

test "intToFloat 64-bit and 32-bit IEEE-754 exactness and zero double-rounding" {
    const u64_vals = [_]u64{
        0,
        1,
        2,
        (1 << 24) - 1,
        1 << 24,
        (1 << 24) + 1,
        0x7FFF_FFFF,
        0x8000_0000,
        0xFFFF_FFFF,
        1 << 32,
        (1 << 52) - 1,
        1 << 52,
        (1 << 52) + 1,
        (1 << 53) - 1,
        1 << 53,
        (1 << 53) + 1,
        (1 << 53) + 2,
        (1 << 53) + 3,
        // Critical u64 -> f32 double-rounding witnesses across exponents 53..63:
        (1 << 53) + (1 << 29),
        (1 << 53) + (1 << 29) + 1,
        (1 << 53) + (1 << 29) - 1,
        (1 << 53) + (1 << 30) + (1 << 29),
        (1 << 53) + (1 << 30) + (1 << 29) + 1,
        (1 << 54) + (1 << 30) + 1,
        (1 << 62) + (1 << 38) + 1,
        (1 << 63) - 1,
        1 << 63,
        (1 << 63) + 1,
        (1 << 63) + (1 << 39),
        (1 << 63) + (1 << 39) + 1,
        (1 << 63) + (1 << 39) + 0x7FF,
        (1 << 63) + (1 << 39) + 0x800,
        0xFFFF_FF7F_FFFF_FFFF,
        0xFFFF_FF80_0000_0000,
        0xFFFF_FF80_0000_0001,
        0xFFFF_FFFF_FFFF_F800,
        0xFFFF_FFFF_FFFF_FFFF,
    };
    const i64_vals = [_]i64{
        0,
        1,
        -1,
        2,
        -2,
        std.math.minInt(i64),
        std.math.minInt(i64) + 1,
        std.math.minInt(i64) + 1024,
        std.math.minInt(i64) + 1025,
        std.math.maxInt(i64),
        std.math.maxInt(i64) - 1,
        std.math.maxInt(i64) - 1024,
        -(1 << 53) - 1,
        -(1 << 53),
        -(1 << 53) + 1,
        (1 << 53) - 1,
        1 << 53,
        (1 << 53) + 1,
        (1 << 53) + 3,
        (1 << 53) + (1 << 29) + 1,
        -(1 << 53) - (1 << 29) - 1,
        -(1 << 32),
        -(1 << 32) + 1,
        -(1 << 32) - 1,
        0x7FFF_FFFF,
        -0x8000_0000,
    };
    const u32_vals = [_]u32{
        0,           1,           2,           (1 << 24) - 1, 1 << 24,     (1 << 24) + 1, (1 << 24) + 2, (1 << 24) + 3,
        0x7FFF_FFFF, 0x8000_0000, 0x8000_0001, 0xFFFF_FF7F,   0xFFFF_FF80, 0xFFFF_FF81,   0xFFFF_FFFF,
    };

    inline for (.{ 2, 4, 8 }) |N| {
        try checkIntToFloatWidth(u64, f64, N, &u64_vals);
        try checkIntToFloatWidth(u64, f32, N, &u64_vals);
        try checkIntToFloatWidth(i64, f64, N, &i64_vals);
        try checkIntToFloatWidth(i64, f32, N, &i64_vals);
    }
    inline for (.{ 4, 8 }) |N| {
        try checkIntToFloatWidth(u32, f32, N, &u32_vals);
        try checkIntToFloatWidth(u32, f64, N, &u32_vals);
    }

    // Randomized 64-bit tie & double-rounding stress sweep.
    var prng = std.Random.DefaultPrng.init(0xC0FFEE_2026_51AD);
    const rand = prng.random();
    var bu: [1024]u64 = undefined;
    var bi: [1024]i64 = undefined;
    for (0..bu.len) |idx| {
        const exp: u6 = @intCast(idx % 64);
        const base: u64 = @as(u64, 1) << exp;
        bu[idx] = base ^ (rand.int(u64) & 0x1FFF) ^ (if (exp >= 29) (@as(u64, 1) << (exp - 24)) else 0);
        bi[idx] = @bitCast(rand.int(u64));
    }
    try checkIntToFloatWidth(u64, f64, 4, &bu);
    try checkIntToFloatWidth(u64, f32, 4, &bu);
    try checkIntToFloatWidth(i64, f64, 4, &bi);
    try checkIntToFloatWidth(i64, f32, 4, &bi);
}

test "clz and ctz exactness across 32-bit and 64-bit edge cases and widths" {
    var u32_vals: [128]u32 = undefined;
    var k: usize = 0;
    u32_vals[k] = 0;
    k += 1;
    u32_vals[k] = std.math.maxInt(u32);
    k += 1;
    u32_vals[k] = 0x80FF_FFFF;
    k += 1;
    u32_vals[k] = 0x8100_00FF;
    k += 1;
    for (0..32) |b| {
        const bit: u32 = @as(u32, 1) << @intCast(b);
        u32_vals[k] = bit;
        k += 1;
        u32_vals[k] = bit - 1;
        k += 1;
        u32_vals[k] = bit | (bit >> 1) | 1;
        k += 1;
    }
    while (k < u32_vals.len) : (k += 1) u32_vals[k] = @truncate(k *% 0x9E37_79B9);

    inline for (.{ u32, i32 }) |T| {
        inline for (.{ 4, 8, 16 }) |N| {
            const D = zev.Block(T, .{ .fixed = N });
            var i: usize = 0;
            while (i < u32_vals.len) : (i += N) {
                var in: [N]T = undefined;
                for (0..N) |j| in[j] = @bitCast(u32_vals[i + j]);
                const got_clz: [N]T = D.clz(in);
                const got_ctz: [N]T = D.ctz(in);
                for (0..N) |j| {
                    try testing.expectEqual(@as(T, @intCast(@clz(in[j]))), got_clz[j]);
                    try testing.expectEqual(@as(T, @intCast(@ctz(in[j]))), got_ctz[j]);
                }
            }
        }
    }

    var u64_vals: [256]u64 = undefined;
    var m: usize = 0;
    u64_vals[m] = 0;
    m += 1;
    u64_vals[m] = std.math.maxInt(u64);
    m += 1;
    u64_vals[m] = 0x0000_0000_80FF_FFFF;
    m += 1;
    u64_vals[m] = 0x80FF_FFFF_0000_0000;
    m += 1;
    for (0..64) |b| {
        const bit: u64 = @as(u64, 1) << @intCast(b);
        u64_vals[m] = bit;
        m += 1;
        u64_vals[m] = bit - 1;
        m += 1;
        u64_vals[m] = bit | 0xFFFF_FFFF;
        m += 1;
    }
    while (m < u64_vals.len) : (m += 1) u64_vals[m] = m *% 0x9E37_79B9_7F4A_7C15;

    inline for (.{ u64, i64 }) |T| {
        inline for (.{ 2, 4, 8 }) |N| {
            const D = zev.Block(T, .{ .fixed = N });
            var i: usize = 0;
            while (i < u64_vals.len) : (i += N) {
                var in: [N]T = undefined;
                for (0..N) |j| in[j] = @bitCast(u64_vals[i + j]);
                const got_clz: [N]T = D.clz(in);
                const got_ctz: [N]T = D.ctz(in);
                for (0..N) |j| {
                    try testing.expectEqual(@as(T, @intCast(@clz(in[j]))), got_clz[j]);
                    try testing.expectEqual(@as(T, @intCast(@ctz(in[j]))), got_ctz[j]);
                }
            }
        }
    }
}

test "conversion and bitcount comptime evaluation matches runtime" {
    const D64 = zev.Block(f64, .{ .fixed = 4 });
    const DU64 = zev.Block(u64, .{ .fixed = 4 });
    const DU32 = zev.Block(u32, .{ .fixed = 8 });

    const c_sat_i64 = comptime D64.floatToIntSat(i64, .{ std.math.nan(f64), -0x1p63, 0x1p63, -42.9 });
    const r_sat_i64 = D64.floatToIntSat(i64, .{ std.math.nan(f64), -0x1p63, 0x1p63, -42.9 });
    try testing.expectEqual(c_sat_i64, r_sat_i64);

    const c_u64_f32 = comptime DU64.intToFloat(f32, .{ 0, (1 << 53) + (1 << 29) + 1, std.math.maxInt(u64), 1 << 63 });
    const r_u64_f32 = DU64.intToFloat(f32, .{ 0, (1 << 53) + (1 << 29) + 1, std.math.maxInt(u64), 1 << 63 });
    try testing.expectEqual(@as([4]u32, @bitCast(c_u64_f32)), @as([4]u32, @bitCast(r_u64_f32)));

    const c_clz = comptime DU32.clz(.{ 0, 1, 0x8000_0000, 0x00FF_FFFF, 0x0001_0000, 0xFFFF_FFFF, 16, 128 });
    const r_clz = DU32.clz(.{ 0, 1, 0x8000_0000, 0x00FF_FFFF, 0x0001_0000, 0xFFFF_FFFF, 16, 128 });
    try testing.expectEqual(c_clz, r_clz);

    const c_ctz = comptime DU32.ctz(.{ 0, 1, 0x8000_0000, 0x00FF_FFFF, 0x0001_0000, 0xFFFF_FFFF, 16, 128 });
    const r_ctz = DU32.ctz(.{ 0, 1, 0x8000_0000, 0x00FF_FFFF, 0x0001_0000, 0xFFFF_FFFF, 16, 128 });
    try testing.expectEqual(c_ctz, r_ctz);

    const DI64 = zev.Block(i64, .{ .fixed = 4 });
    const c_nsat_i64_i32 = comptime DI64.narrowSat(i32, .{ std.math.minInt(i64), -0x8000_0001, 0x7FFF_FFFF, 0x8000_0000 });
    const r_nsat_i64_i32 = DI64.narrowSat(i32, .{ std.math.minInt(i64), -0x8000_0001, 0x7FFF_FFFF, 0x8000_0000 });
    try testing.expectEqual(c_nsat_i64_i32, r_nsat_i64_i32);

    const c_nsat_i64_u32 = comptime DI64.narrowSat(u32, .{ -1, 0, 0xFFFF_FFFF, 0x1_0000_0000 });
    const r_nsat_i64_u32 = DI64.narrowSat(u32, .{ -1, 0, 0xFFFF_FFFF, 0x1_0000_0000 });
    try testing.expectEqual(c_nsat_i64_u32, r_nsat_i64_u32);

    const c_nsat_u64_i32 = comptime DU64.narrowSat(i32, .{ 0, 0x7FFF_FFFF, 0x8000_0000, std.math.maxInt(u64) });
    const r_nsat_u64_i32 = DU64.narrowSat(i32, .{ 0, 0x7FFF_FFFF, 0x8000_0000, std.math.maxInt(u64) });
    try testing.expectEqual(c_nsat_u64_i32, r_nsat_u64_i32);
}

fn scalarNarrowSat(comptime T: type, comptime U: type, v: T) U {
    const scalar: i128 = v;
    return @intCast(@min(@max(scalar, @as(i128, std.math.minInt(U))), @as(i128, std.math.maxInt(U))));
}

noinline fn checkNarrowSatWidth(comptime T: type, comptime U: type, comptime N: usize, vals: []const T) !void {
    const D = zev.Block(T, .{ .fixed = N });
    var i: usize = 0;
    while (i < vals.len) : (i += N) {
        var in: [N]T = undefined;
        for (0..N) |j| in[j] = vals[(i + j) % vals.len];
        std.mem.doNotOptimizeAway(&in);
        const out: [N]U = D.narrowSat(U, in);
        for (0..N) |j| {
            const exp = scalarNarrowSat(T, U, in[j]);
            if (exp != out[j]) {
                std.debug.print("narrowSat T={s} U={s} N={d} j={d} in={d} exp={d} got={d}\n", .{
                    @typeName(T), @typeName(U), N, j, in[j], exp, out[j],
                });
            }
            try testing.expectEqual(exp, out[j]);
        }
    }
}

fn checkNarrowSatPair(comptime T: type, comptime U: type, vals: []const T) !void {
    inline for (.{ 1, 2, 4, 8, 16, 32, 64 }) |N| {
        try checkNarrowSatWidth(T, U, N, vals);
    }
}

test "narrowSat exactness across all 24 (T, U) pairs and widths 1..64" {
    var prng = std.Random.DefaultPrng.init(0x5A7_2026_9E37_79B9);
    const rand = prng.random();

    // 16-bit sources -> u8, i8
    inline for (.{ u16, i16 }) |T| {
        var vals: [256]T = undefined;
        const fixed = [_]i64{
            std.math.minInt(T),      std.math.minInt(i8) - 1, std.math.minInt(i8),     std.math.minInt(i8) + 1,
            -1,                      0,                       1,                       std.math.maxInt(i8) - 1,
            std.math.maxInt(i8),     std.math.maxInt(i8) + 1, std.math.maxInt(u8) - 1, std.math.maxInt(u8),
            std.math.maxInt(u8) + 1, 0x0100,                  0x01ff,                  0x0200,
            0x7ffe,                  0x7fff,                  std.math.maxInt(T) - 1,  std.math.maxInt(T),
        };
        var k: usize = 0;
        for (fixed) |f| {
            if (f >= std.math.minInt(T) and f <= std.math.maxInt(T)) {
                vals[k] = @intCast(f);
                k += 1;
            }
        }
        while (k < vals.len) : (k += 1) vals[k] = @bitCast(rand.int(u16));
        inline for (.{ u8, i8 }) |U| try checkNarrowSatPair(T, U, &vals);
    }

    // 32-bit sources -> u16, i16, u8, i8
    inline for (.{ u32, i32 }) |T| {
        var vals: [256]T = undefined;
        const fixed = [_]i64{
            std.math.minInt(T),          std.math.minInt(T) + 1,       std.math.minInt(T) + 0x7fff, std.math.minInt(T) + 0x8000,
            std.math.minInt(T) + 0xffff, std.math.minInt(T) + 0x10000, -65536,                      -65535,
            -32769,                      -32768,                       -32767,                      -129,
            -128,                        -127,                         -1,                          0,
            1,                           126,                          127,                         128,
            254,                         255,                          256,                         32766,
            32767,                       32768,                        65534,                       65535,
            65536,                       0x00ff_ffff,                  0x0100_0000,                 0x01ff_ffff,
            0x0200_0000,                 0x7fff_7fff,                  0x7fff_8000,                 0x7fff_fffe,
            0x7fff_ffff,                 std.math.maxInt(T) - 1,       std.math.maxInt(T),
        };
        var k: usize = 0;
        for (fixed) |f| {
            if (f >= std.math.minInt(T) and f <= std.math.maxInt(T)) {
                vals[k] = @intCast(f);
                k += 1;
            }
        }
        while (k < vals.len) : (k += 1) vals[k] = @bitCast(rand.int(u32));
        inline for (.{ u16, i16, u8, i8 }) |U| try checkNarrowSatPair(T, U, &vals);
    }

    // 64-bit sources -> u32, i32, u16, i16, u8, i8
    inline for (.{ u64, i64 }) |T| {
        var vals: [256]T = undefined;
        const fixed = [_]i128{
            std.math.minInt(T),        std.math.minInt(T) + 1,
            -@as(i128, 0x1_0000_0001), -@as(i128, 0x1_0000_0000),
            -@as(i128, 0xffff_ffff),   -@as(i128, 0x8000_0001),
            -@as(i128, 0x8000_0000),   -@as(i128, 0x7fff_ffff),
            -65536,                    -65535,
            -32769,                    -32768,
            -32767,                    -129,
            -128,                      -127,
            -1,                        0,
            1,                         126,
            127,                       128,
            254,                       255,
            256,                       32766,
            32767,                     32768,
            65534,                     65535,
            65536,                     0x00ff_ffff,
            0x0100_0000,               0x01ff_ffff,
            0x0200_0000,               0x7fff_fffe,
            0x7fff_ffff,               0x8000_0000,
            0x8000_0001,               0xffff_fffe,
            0xffff_ffff,               0x1_0000_0000,
            0x1_0000_0001,             0x1_7fff_ffff,
            0x1_8000_0000,             0x7fff_ffff_0000_0000,
            std.math.maxInt(T) - 1,    std.math.maxInt(T),
        };
        var k: usize = 0;
        for (fixed) |f| {
            if (f >= std.math.minInt(T) and f <= std.math.maxInt(T)) {
                vals[k] = @intCast(f);
                k += 1;
            }
        }
        while (k < vals.len) : (k += 1) vals[k] = @bitCast(rand.int(u64));
        inline for (.{ u32, i32, u16, i16, u8, i8 }) |U| try checkNarrowSatPair(T, U, &vals);
    }
}
