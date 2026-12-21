//! Ordinary slice kernels using the extended portable primitives.
const z = @import("zev");

/// Lowercase hexadecimal encoding. Input and output do not overlap.
pub fn hex(input: []const u8, output: []u8) !usize {
    if (input.len > output.len / 2) return error.OutputTooSmall;
    const D = z.Block(u8, .{ .fixed = 16 });
    const alphabet: D.V = "0123456789abcdef".*;
    var chunks = D.chunks(input.len);
    while (chunks.full()) |chunk| {
        const bytes = chunk.load(input);
        const high: [16]u8 = D.tableLookup(alphabet, D.shiftRight(bytes, 4));
        const low: [16]u8 = D.tableLookup(alphabet, bytes & D.splat(15));
        for (0..16) |lane| {
            output[(chunk.offset + lane) * 2] = high[lane];
            output[(chunk.offset + lane) * 2 + 1] = low[lane];
        }
    }
    if (chunks.tail()) |tail| {
        const bytes = tail.loadOr(input, 0);
        const high: [16]u8 = D.tableLookup(alphabet, D.shiftRight(bytes, 4));
        const low: [16]u8 = D.tableLookup(alphabet, bytes & D.splat(15));
        for (0..tail.len) |lane| {
            output[(tail.offset + lane) * 2] = high[lane];
            output[(tail.offset + lane) * 2 + 1] = low[lane];
        }
    }
    return input.len * 2;
}

/// Apply Q0.16 gain to two u16 planes, then average upwards. Each gain
/// product is independently rounded down by dividing by 65536.
pub fn gainBlend(a: []const u16, b: []const u16, gain: u16, output: []u16) !void {
    if (a.len != b.len or output.len != a.len) return error.LengthMismatch;
    const D = z.Block(u16, .native);
    var chunks = D.chunks(a.len);
    while (chunks.full()) |chunk| {
        const left = D.mulHigh(chunk.load(a), D.splat(gain));
        const right = D.mulHigh(chunk.load(b), D.splat(gain));
        chunk.store(output, D.averageCeil(left, right));
    }
    if (chunks.tail()) |tail| {
        const left = D.mulHigh(tail.loadOr(a, 0), D.splat(gain));
        const right = D.mulHigh(tail.loadOr(b, 0), D.splat(gain));
        tail.store(output, D.averageCeil(left, right));
    }
}

/// Normalize signed PCM to [-1,1), retaining lane count during conversion.
pub fn pcmToFloat(input: []const i16, output: []f32) !void {
    if (input.len != output.len) return error.LengthMismatch;
    const D = z.Block(i16, .{ .fixed = 8 });
    const F = D.rebind(f32);
    var chunks = D.chunks(input.len);
    while (chunks.full()) |chunk| F.store(output[chunk.offset..], D.intToFloat(f32, chunk.load(input)) * F.splat(1.0 / 32768.0));
    if (chunks.tail()) |tail| {
        const result: [8]f32 = D.intToFloat(f32, tail.loadOr(input, 0)) * F.splat(1.0 / 32768.0);
        @memcpy(output[tail.offset..], result[0..tail.len]);
    }
}

/// Quantize normalized grayscale with ties-to-even and saturate to a byte.
/// Negative values become zero, values above one become 255, NaN becomes zero.
pub fn quantize(input: []const f32, output: []u8) !void {
    if (input.len != output.len) return error.LengthMismatch;
    const D = z.Block(f32, .{ .fixed = 8 });
    const B = D.rebind(u8);
    var chunks = D.chunks(input.len);
    while (chunks.full()) |chunk| B.store(output[chunk.offset..], D.floatToIntSat(u8, D.roundTiesEven(chunk.load(input) * D.splat(255))));
    if (chunks.tail()) |tail| {
        const result: [8]u8 = D.floatToIntSat(u8, D.roundTiesEven(tail.loadOr(input, 0) * D.splat(255)));
        @memcpy(output[tail.offset..], result[0..tail.len]);
    }
}
