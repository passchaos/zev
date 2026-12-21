//! Generate reflected fold and Barrett constants for a monic CRC-32 polynomial.
pub const Keys = struct { k1: u64, k2: u64, k3: u64, k4: u64, k5: u64, poly: u64, mu: u64 };

fn reflectedPower(polynomial: u32, steps: usize) u64 {
    var value: u32 = 1;
    for (0..steps) |_| value = (value >> 1) ^ (polynomial & (0 -% (value & 1)));
    return @as(u64, value) << 1;
}

pub fn keys(comptime reflected: u32) Keys {
    @setEvalBranchQuota(20000);
    const normal: u128 = (@as(u128, 1) << 32) | @bitReverse(reflected);
    var remainder: u128 = @as(u128, 1) << 64;
    var quotient: u64 = 0;
    while (remainder >= @as(u128, 1) << 32) {
        const shift: u7 = @intCast(127 - @clz(remainder) - 32);
        quotient ^= @as(u64, 1) << @as(u6, @intCast(shift));
        remainder ^= normal << shift;
    }
    return .{
        .k1 = reflectedPower(reflected, 513),
        .k2 = reflectedPower(reflected, 449),
        .k3 = reflectedPower(reflected, 129),
        .k4 = reflectedPower(reflected, 65),
        .k5 = reflectedPower(reflected, 33),
        .poly = (@as(u64, reflected) << 1) | 1,
        .mu = @bitReverse(quotient) >> 31,
    };
}
