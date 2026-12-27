// 8-channel 256-bit AVX2 Load, Store, Pack & Unpack (256 bytes)

const Bytes32 = @Vector(32, u8);
const Dwords8 = @Vector(8, u32);
const Qwords4 = @Vector(4, u64);

inline fn finish8x8InLane(comptime Prim: type, u: [8]Bytes32) [8]Bytes32 {
    const lo = Prim.transpose4x4InLaneDwords(@bitCast(u[0]), @bitCast(u[2]), @bitCast(u[4]), @bitCast(u[6]));
    const hi = Prim.transpose4x4InLaneDwords(@bitCast(u[1]), @bitCast(u[3]), @bitCast(u[5]), @bitCast(u[7]));
    return .{
        @bitCast(lo[0]), @bitCast(lo[1]), @bitCast(lo[2]), @bitCast(lo[3]),
        @bitCast(hi[0]), @bitCast(hi[1]), @bitCast(hi[2]), @bitCast(hi[3]),
    };
}

inline fn transpose8x8InLaneWords(comptime Prim: type, a: [8]Bytes32) [8]Bytes32 {
    var t: [8]Bytes32 = undefined;
    inline for (0..4) |k| {
        t[k * 2] = Prim.vpunpckLo(2, a[k * 2], a[k * 2 + 1]);
        t[k * 2 + 1] = Prim.vpunpckHi(2, a[k * 2], a[k * 2 + 1]);
    }
    return finish8x8InLane(Prim, t);
}

inline fn unpack8BytePairs(comptime Prim: type, a: [8]Bytes32) [8]Bytes32 {
    var t: [8]Bytes32 = undefined;
    inline for (0..4) |k| {
        t[k * 2] = Prim.vpunpckLo(1, a[k * 2], a[k * 2 + 1]);
        t[k * 2 + 1] = Prim.vpunpckHi(1, a[k * 2], a[k * 2 + 1]);
    }
    var u: [8]Bytes32 = undefined;
    inline for (0..4) |k| {
        u[k * 2] = Prim.vpunpckLo(1, t[k * 2], t[k * 2 + 1]);
        u[k * 2 + 1] = Prim.vpunpckHi(1, t[k * 2], t[k * 2 + 1]);
    }
    return finish8x8InLane(Prim, u);
}

inline fn combineHalves8(comptime Prim: type, f: [8]Bytes32) [8]Bytes32 {
    var out: [8]Bytes32 = undefined;
    inline for (0..4) |k| {
        out[k] = Prim.combineLo128(Bytes32, f[k * 2], f[k * 2 + 1]);
        out[k + 4] = Prim.combineHi128(Bytes32, f[k * 2], f[k * 2 + 1]);
    }
    return out;
}

pub inline fn load8_256(comptime Prim: type, comptime T: type, src: [*]const u8) [8]@Vector(32 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1, 2 => {
            var a: [8]Bytes32 = undefined;
            inline for (0..7) |k| a[k] = Prim.loadPair128(Bytes32, src, k * 16, k * 16 + 128);
            a[7] = Prim.loadPair128Last(Bytes32, src, 112, 240);
            return if (@sizeOf(T) == 1) @bitCast(unpack8BytePairs(Prim, a)) else @bitCast(transpose8x8InLaneWords(Prim, a));
        },
        4 => {
            var a: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                a[k * 2] = Prim.loadPair128(Bytes32, src, k * 32, k * 32 + 128);
                a[k * 2 + 1] = if (k == 3) Prim.loadPair128Last(Bytes32, src, 112, 240) else Prim.loadPair128(Bytes32, src, k * 32 + 16, k * 32 + 144);
            }
            return @bitCast(finish8x8InLane(Prim, a));
        },
        8 => {
            var out: [8]@Vector(4, T) = undefined;
            inline for (0..4) |g| {
                const p0 = Prim.loadPair128(Qwords4, src, g * 16, g * 16 + 128);
                const p1 = if (g == 3) Prim.loadPair128Last(Qwords4, src, g * 16 + 64, g * 16 + 192) else Prim.loadPair128(Qwords4, src, g * 16 + 64, g * 16 + 192);
                out[g * 2] = @bitCast(Prim.vpunpckLo(8, p0, p1));
                out[g * 2 + 1] = @bitCast(Prim.vpunpckHi(8, p0, p1));
            }
            return out;
        },
        else => @compileError("unsupported element size"),
    }
}

pub inline fn unpack8_256(comptime Prim: type, comptime T: type, rows: [8]Bytes32) [8]@Vector(32 / @sizeOf(T), T) {
    var a: [8]Bytes32 = undefined;
    inline for (0..4) |k| {
        a[k * 2] = Prim.combineLo128(Bytes32, rows[k], rows[k + 4]);
        a[k * 2 + 1] = Prim.combineHi128(Bytes32, rows[k], rows[k + 4]);
    }
    return switch (@sizeOf(T)) {
        1 => @bitCast(unpack8BytePairs(Prim, a)),
        2 => @bitCast(transpose8x8InLaneWords(Prim, a)),
        4 => @bitCast(finish8x8InLane(Prim, a)),
        8 => blk: {
            const order = [4][2]usize{ .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 } };
            var out: [8]@Vector(4, T) = undefined;
            inline for (order, 0..) |idx, g| {
                const p0: Qwords4 = @bitCast(a[idx[0]]);
                const p1: Qwords4 = @bitCast(a[idx[1]]);
                out[g * 2] = @bitCast(Prim.vpunpckLo(8, p0, p1));
                out[g * 2 + 1] = @bitCast(Prim.vpunpckHi(8, p0, p1));
            }
            break :blk out;
        },
        else => @compileError("unsupported element size"),
    };
}

pub inline fn pack8_256(comptime Prim: type, comptime T: type, values: [8]@Vector(32 / @sizeOf(T), T)) [8]Bytes32 {
    switch (@sizeOf(T)) {
        1 => {
            var p: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                const a: Bytes32 = @bitCast(values[k * 2]);
                const b: Bytes32 = @bitCast(values[k * 2 + 1]);
                p[k * 2] = Prim.vpunpckLo(1, a, b);
                p[k * 2 + 1] = Prim.vpunpckHi(1, a, b);
            }
            var q: [8]Bytes32 = undefined;
            inline for ([4][2]usize{ .{ 0, 2 }, .{ 1, 3 }, .{ 4, 6 }, .{ 5, 7 } }, 0..) |idx, k| {
                q[k * 2] = Prim.vpunpckLo(2, p[idx[0]], p[idx[1]]);
                q[k * 2 + 1] = Prim.vpunpckHi(2, p[idx[0]], p[idx[1]]);
            }
            var f: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                f[k * 2] = Prim.vpunpckLo(4, q[k], q[k + 4]);
                f[k * 2 + 1] = Prim.vpunpckHi(4, q[k], q[k + 4]);
            }
            return combineHalves8(Prim, f);
        },
        2 => return combineHalves8(Prim, transpose8x8InLaneWords(Prim, @bitCast(values))),
        4 => {
            const lo = Prim.transpose4x4InLaneDwords(@bitCast(values[0]), @bitCast(values[1]), @bitCast(values[2]), @bitCast(values[3]));
            const hi = Prim.transpose4x4InLaneDwords(@bitCast(values[4]), @bitCast(values[5]), @bitCast(values[6]), @bitCast(values[7]));
            var out: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                out[k] = @bitCast(Prim.combineLo128(Dwords8, lo[k], hi[k]));
                out[k + 4] = @bitCast(Prim.combineHi128(Dwords8, lo[k], hi[k]));
            }
            return out;
        },
        8 => {
            var f: [8]Bytes32 = undefined;
            inline for (0..4) |k| {
                const a: Qwords4 = @bitCast(values[k * 2]);
                const b: Qwords4 = @bitCast(values[k * 2 + 1]);
                f[k] = @bitCast(Prim.vpunpckLo(8, a, b));
                f[k + 4] = @bitCast(Prim.vpunpckHi(8, a, b));
            }
            return combineHalves8(Prim, f);
        },
        else => @compileError("unsupported element size"),
    }
}

pub inline fn store8_256(comptime Prim: type, comptime T: type, dst: [*]u8, values: [8]@Vector(32 / @sizeOf(T), T)) void {
    const rows = pack8_256(Prim, T, values);
    inline for (rows, 0..) |row, k| Prim.store32(dst, k * 32, row);
}
