//! Generate reflected fold, tail-fold, Barrett, and GF(2) shift constants for a monic CRC-32 polynomial.
pub const Fold128 = @Vector(2, u64);

pub const Keys = struct {
    k2048_lo: u64,
    k2048_hi: u64,
    k1024_lo: u64,
    k1024_hi: u64,
    k1: u64,
    k2: u64,
    k256_lo: u64,
    k256_hi: u64,
    k3: u64,
    k4: u64,
    k5: u64,
    poly: u64,
    mu: u64,
};

fn reflectedPower(polynomial: u32, steps: usize) u64 {
    var value: u32 = 1;
    for (0..steps) |_| value = (value >> 1) ^ (polynomial & (0 -% (value & 1)));
    return @as(u64, value) << 1;
}

pub fn keys(comptime reflected: u32) Keys {
    @setEvalBranchQuota(50000);
    const normal: u128 = (@as(u128, 1) << 32) | @bitReverse(reflected);
    var remainder: u128 = @as(u128, 1) << 64;
    var quotient: u64 = 0;
    while (remainder >= @as(u128, 1) << 32) {
        const shift: u7 = @intCast(127 - @clz(remainder) - 32);
        quotient ^= @as(u64, 1) << @as(u6, @intCast(shift));
        remainder ^= normal << shift;
    }
    return .{
        .k2048_lo = reflectedPower(reflected, 2049),
        .k2048_hi = reflectedPower(reflected, 1985),
        .k1024_lo = reflectedPower(reflected, 1025),
        .k1024_hi = reflectedPower(reflected, 961),
        .k1 = reflectedPower(reflected, 513),
        .k2 = reflectedPower(reflected, 449),
        .k256_lo = reflectedPower(reflected, 257),
        .k256_hi = reflectedPower(reflected, 193),
        .k3 = reflectedPower(reflected, 129),
        .k4 = reflectedPower(reflected, 65),
        .k5 = reflectedPower(reflected, 33),
        .poly = (@as(u64, reflected) << 1) | 1,
        .mu = @bitReverse(quotient) >> 31,
    };
}

/// Constants to fold a 128-bit state forward by `rem` bytes (1..15) into the
/// top `rem` bytes of a masked overlapping 16-byte tail load — zero shifts,
/// pure SSE2+PCLMUL (and AArch64 NEON+PMULL).
pub fn tailKeys(comptime reflected: u32) [16]Fold128 {
    @setEvalBranchQuota(20000);
    var table: [16]Fold128 = undefined;
    table[0] = .{ 0, 0 };
    for (1..16) |rem| {
        const k_lo = reflectedPower(reflected, 8 * rem + 1);
        const k_hi: u64 = if (rem >= 8)
            reflectedPower(reflected, 8 * rem - 63)
        else
            @as(u64, 1) << @intCast(64 - 8 * rem);
        table[rem] = .{ k_lo, k_hi };
    }
    return table;
}

/// Masks keeping the top `rem` bytes (bytes `[16 - rem .. 16)`) and zeroing
/// the low `16 - rem` overlapping bytes.
pub const top_byte_masks: [16]Fold128 = blk: {
    var table: [16]Fold128 = undefined;
    table[0] = .{ 0, 0 };
    for (1..16) |rem| {
        const zero_bits: u7 = @intCast((16 - rem) * 8);
        const mask: u128 = (~@as(u128, 0)) << zero_bits;
        table[rem] = @bitCast(mask);
    }
    break :blk table;
};

// GF(2) 32x32 linear operators for fast O(log N) comptime CRC shift constants.
const Matrix32 = [32]u32;

fn matrixMulVec(mat: Matrix32, vec: u32) u32 {
    var sum: u32 = 0;
    var v = vec;
    var row: usize = 0;
    while (v != 0) : ({
        v >>= 1;
        row += 1;
    }) {
        if (v & 1 != 0) sum ^= mat[row];
    }
    return sum;
}

fn matrixSquare(mat: Matrix32) Matrix32 {
    var out: Matrix32 = undefined;
    for (0..32) |i| out[i] = matrixMulVec(mat, mat[i]);
    return out;
}

fn zeroByteMatrix(comptime reflected: u32, comptime n_bytes: usize) Matrix32 {
    @setEvalBranchQuota(2_000_000);
    // Start with operator for 1 bit (multiply by x mod P in reflected form).
    var odd: Matrix32 = undefined;
    odd[0] = reflected;
    for (1..32) |i| odd[i] = @as(u32, 1) << @intCast(i - 1);
    // Square 3 times: 1 bit -> 2 -> 4 -> 8 bits (1 byte).
    var sq = matrixSquare(odd); // 2 bits
    sq = matrixSquare(sq); // 4 bits
    var step = matrixSquare(sq); // 8 bits (1 byte)

    var result: Matrix32 = undefined;
    for (0..32) |i| result[i] = @as(u32, 1) << @intCast(i);

    var remaining = n_bytes;
    while (remaining != 0) : (remaining >>= 1) {
        if (remaining & 1 != 0) {
            var next: Matrix32 = undefined;
            for (0..32) |i| next[i] = matrixMulVec(step, result[i]);
            result = next;
        }
        step = matrixSquare(step);
    }
    return result;
}

/// Pure-SSE4.2 / scalar 8-nibble combine table (512 bytes) for advancing a
/// raw CRC-32 state by `n_bytes` zero bytes.
pub fn shiftNibbleTable(comptime reflected: u32, comptime n_bytes: usize) [8][16]u32 {
    @setEvalBranchQuota(2_000_000);
    const mat = zeroByteMatrix(reflected, n_bytes);
    var table: [8][16]u32 = undefined;
    for (0..8) |nib| {
        const shift: u5 = @intCast(nib * 4);
        for (0..16) |val| {
            table[nib][val] = matrixMulVec(mat, @as(u32, @intCast(val)) << shift);
        }
    }
    return table;
}

/// Pure-SSE4.2 / scalar 4-byte combine table (4 KiB) for advancing a
/// raw CRC-32 state by `n_bytes` zero bytes.
pub fn shiftByteTable(comptime reflected: u32, comptime n_bytes: usize) [4][256]u32 {
    @setEvalBranchQuota(2_000_000);
    const mat = zeroByteMatrix(reflected, n_bytes);
    var table: [4][256]u32 = undefined;
    for (0..4) |byte_idx| {
        const shift: u5 = @intCast(byte_idx * 8);
        for (0..256) |val| {
            table[byte_idx][val] = matrixMulVec(mat, @as(u32, @intCast(val)) << shift);
        }
    }
    return table;
}

/// Single 32-bit constant K such that `crc32q(0, clmul(c, K))` advances a raw
/// Castagnoli CRC-32C state `c` by `n_bytes` zero bytes (`n_bytes >= 8`).
pub fn castagnoliShiftPclmul(comptime n_bytes: usize) u64 {
    @setEvalBranchQuota(2_000_000);
    // Advance 0x80000000 by (8 * n_bytes - 33) bits == advance 1 by (8 * n_bytes - 64) bits == (n_bytes - 8) bytes!
    const mat = zeroByteMatrix(0x82f63b78, n_bytes - 8);
    return matrixMulVec(mat, 1);
}
