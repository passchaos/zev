// 8-channel 128-bit SSE2 / SSSE3 / SSE4.1 / AVX Unpack & Pack (128 bytes)

const Bytes16 = @Vector(16, u8);

inline fn transpose8x8Words128(comptime Prim: type, a: [8]Bytes16) [8]Bytes16 {
    var t: [8]Bytes16 = undefined;
    inline for (0..4) |k| {
        t[k * 2] = Prim.vunpackLo128(2, a[k * 2], a[k * 2 + 1]);
        t[k * 2 + 1] = Prim.vunpackHi128(2, a[k * 2], a[k * 2 + 1]);
    }
    const m0 = Prim.vunpackLo128(4, t[0], t[2]);
    const m1 = Prim.vunpackHi128(4, t[0], t[2]);
    const m2 = Prim.vunpackLo128(4, t[4], t[6]);
    const m3 = Prim.vunpackHi128(4, t[4], t[6]);
    const m4 = Prim.vunpackLo128(4, t[1], t[3]);
    const m5 = Prim.vunpackHi128(4, t[1], t[3]);
    const m6 = Prim.vunpackLo128(4, t[5], t[7]);
    const m7 = Prim.vunpackHi128(4, t[5], t[7]);
    return .{
        Prim.vunpackLo128(8, m0, m2),
        Prim.vunpackHi128(8, m0, m2),
        Prim.vunpackLo128(8, m1, m3),
        Prim.vunpackHi128(8, m1, m3),
        Prim.vunpackLo128(8, m4, m6),
        Prim.vunpackHi128(8, m4, m6),
        Prim.vunpackLo128(8, m5, m7),
        Prim.vunpackHi128(8, m5, m7),
    };
}

pub inline fn unpack8_128(comptime Prim: type, comptime T: type, rows: [8]@Vector(16 / @sizeOf(T), T)) [8]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            var t: [8]Bytes16 = undefined;
            inline for (0..4) |k| {
                const a: Bytes16 = @bitCast(rows[k * 2]);
                const b: Bytes16 = @bitCast(rows[k * 2 + 1]);
                t[k * 2] = Prim.vunpackLo128(1, a, b);
                t[k * 2 + 1] = Prim.vunpackHi128(1, a, b);
            }
            var u: [8]Bytes16 = undefined;
            inline for (0..4) |k| {
                u[k * 2] = Prim.vunpackLo128(1, t[k * 2], t[k * 2 + 1]);
                u[k * 2 + 1] = Prim.vunpackHi128(1, t[k * 2], t[k * 2 + 1]);
            }
            const v0 = Prim.vunpackLo128(4, u[0], u[2]);
            const v1 = Prim.vunpackHi128(4, u[0], u[2]);
            const v2 = Prim.vunpackLo128(4, u[4], u[6]);
            const v3 = Prim.vunpackHi128(4, u[4], u[6]);
            const v4 = Prim.vunpackLo128(4, u[1], u[3]);
            const v5 = Prim.vunpackHi128(4, u[1], u[3]);
            const v6 = Prim.vunpackLo128(4, u[5], u[7]);
            const v7 = Prim.vunpackHi128(4, u[5], u[7]);
            return .{
                @bitCast(Prim.vunpackLo128(8, v0, v2)),
                @bitCast(Prim.vunpackHi128(8, v0, v2)),
                @bitCast(Prim.vunpackLo128(8, v1, v3)),
                @bitCast(Prim.vunpackHi128(8, v1, v3)),
                @bitCast(Prim.vunpackLo128(8, v4, v6)),
                @bitCast(Prim.vunpackHi128(8, v4, v6)),
                @bitCast(Prim.vunpackLo128(8, v5, v7)),
                @bitCast(Prim.vunpackHi128(8, v5, v7)),
            };
        },
        2 => return @bitCast(transpose8x8Words128(Prim, @bitCast(rows))),
        4 => {
            const lo = Prim.unpack4_128(T, .{ rows[0], rows[2], rows[4], rows[6] });
            const hi = Prim.unpack4_128(T, .{ rows[1], rows[3], rows[5], rows[7] });
            return .{ lo[0], lo[1], lo[2], lo[3], hi[0], hi[1], hi[2], hi[3] };
        },
        8 => return .{
            Prim.vunpackLo128(8, rows[0], rows[4]),
            Prim.vunpackHi128(8, rows[0], rows[4]),
            Prim.vunpackLo128(8, rows[1], rows[5]),
            Prim.vunpackHi128(8, rows[1], rows[5]),
            Prim.vunpackLo128(8, rows[2], rows[6]),
            Prim.vunpackHi128(8, rows[2], rows[6]),
            Prim.vunpackLo128(8, rows[3], rows[7]),
            Prim.vunpackHi128(8, rows[3], rows[7]),
        },
        else => @compileError("unsupported element size"),
    }
}

pub inline fn pack8_128(comptime Prim: type, comptime T: type, values: [8]@Vector(16 / @sizeOf(T), T)) [8]@Vector(16 / @sizeOf(T), T) {
    switch (@sizeOf(T)) {
        1 => {
            var p: [8]Bytes16 = undefined;
            inline for (0..4) |k| {
                const a: Bytes16 = @bitCast(values[k * 2]);
                const b: Bytes16 = @bitCast(values[k * 2 + 1]);
                p[k * 2] = Prim.vunpackLo128(1, a, b);
                p[k * 2 + 1] = Prim.vunpackHi128(1, a, b);
            }
            const q0 = Prim.vunpackLo128(2, p[0], p[2]);
            const q1 = Prim.vunpackHi128(2, p[0], p[2]);
            const q2 = Prim.vunpackLo128(2, p[1], p[3]);
            const q3 = Prim.vunpackHi128(2, p[1], p[3]);
            const q4 = Prim.vunpackLo128(2, p[4], p[6]);
            const q5 = Prim.vunpackHi128(2, p[4], p[6]);
            const q6 = Prim.vunpackLo128(2, p[5], p[7]);
            const q7 = Prim.vunpackHi128(2, p[5], p[7]);
            return .{
                @bitCast(Prim.vunpackLo128(4, q0, q4)),
                @bitCast(Prim.vunpackHi128(4, q0, q4)),
                @bitCast(Prim.vunpackLo128(4, q1, q5)),
                @bitCast(Prim.vunpackHi128(4, q1, q5)),
                @bitCast(Prim.vunpackLo128(4, q2, q6)),
                @bitCast(Prim.vunpackHi128(4, q2, q6)),
                @bitCast(Prim.vunpackLo128(4, q3, q7)),
                @bitCast(Prim.vunpackHi128(4, q3, q7)),
            };
        },
        2 => return @bitCast(transpose8x8Words128(Prim, @bitCast(values))),
        4 => {
            const lo = Prim.pack4_128(T, .{ values[0], values[1], values[2], values[3] });
            const hi = Prim.pack4_128(T, .{ values[4], values[5], values[6], values[7] });
            return .{ lo[0], hi[0], lo[1], hi[1], lo[2], hi[2], lo[3], hi[3] };
        },
        8 => return .{
            Prim.vunpackLo128(8, values[0], values[1]),
            Prim.vunpackLo128(8, values[2], values[3]),
            Prim.vunpackLo128(8, values[4], values[5]),
            Prim.vunpackLo128(8, values[6], values[7]),
            Prim.vunpackHi128(8, values[0], values[1]),
            Prim.vunpackHi128(8, values[2], values[3]),
            Prim.vunpackHi128(8, values[4], values[5]),
            Prim.vunpackHi128(8, values[6], values[7]),
        },
        else => @compileError("unsupported element size"),
    }
}
