const std = @import("std");

fn transfer(comptime T: type) fn (T, []const T, []T) T {
    return struct {
        fn run(seed: T, source: []const T, destination: []T) T {
            const n = @min(source.len, destination.len);
            @memcpy(destination[0..n], source[0..n]);
            return seed;
        }
    }.run;
}

pub const u8Value = transfer(u8);
pub const i8Value = transfer(i8);
pub const u16Value = transfer(u16);
pub const i16Value = transfer(i16);
pub const u32Value = transfer(u32);
pub const i32Value = transfer(i32);
pub const u64Value = transfer(u64);
pub const i64Value = transfer(i64);
pub const usizeValue = transfer(usize);
pub const isizeValue = transfer(isize);
pub const f32Value = transfer(f32);
pub const f64Value = transfer(f64);

// These signatures exceed the integer and floating argument register budgets.
pub fn integerRegisters(a: u8, b: i8, c: u16, d: i16, e: u32, f: i32, g: u64, h: i64, i: usize, j: isize) u64 {
    const values = [_]u64{ a, @as(u8, @bitCast(b)), c, @as(u16, @bitCast(d)), e, @as(u32, @bitCast(f)), g, @bitCast(h), i, @as(usize, @bitCast(j)) };
    var result: u64 = 0;
    for (values, 0..) |value, index| result ^= std.math.rotl(u64, value, @as(u6, @intCast(index * 5)));
    return result;
}

pub fn floatingRegisters(a: f32, b: f64, c: f32, d: f64, e: f32, f: f64, g: f32, h: f64, i: f32, j: f64) f64 {
    @setFloatMode(.strict);
    return @as(f64, a) + b + @as(f64, c) + d + @as(f64, e) + f + @as(f64, g) + h + @as(f64, i) + j;
}

pub fn mixedRegisters(a: u8, b: f32, c: u64, d: f64, e: i16, f: f32, g: usize, h: f64, i: i64, j: f32, k: u32, l: f64) u64 {
    const values = [_]u64{ a, @as(u32, @bitCast(b)), c, @bitCast(d), @as(u16, @bitCast(e)), @as(u32, @bitCast(f)), g, @bitCast(h), @bitCast(i), @as(u32, @bitCast(j)), k, @bitCast(l) };
    var result: u64 = 0;
    for (values, 0..) |value, index| result ^= std.math.rotl(u64, value, @as(u6, @intCast(index * 5)));
    return result;
}

pub fn noResult(destination: []u64, value: u64) void {
    @memset(destination, value);
}

pub fn interleavedSlices(prefix: u8, source: []const f32, scale: f64, tags: []u16, bias: i64, destination: []f64) f32 {
    @setFloatMode(.strict);
    const n = @min(source.len, tags.len, destination.len);
    for (0..n) |i| {
        tags[i] = @as(u16, prefix) + @as(u16, @intCast(i));
        destination[i] = scale * @as(f64, source[i]) + @as(f64, @floatFromInt(bias));
    }
    return if (source.len == 0) 0 else source[0];
}
