//! Comptime-generated, single-base-register packed SSE2 LUT tables for
//! collision-free compaction and suffix-expansion networks (pure SSE2).
const std = @import("std");

pub const Qwords2 = @Vector(2, u64);
pub const Dwords4 = @Vector(4, u32);
pub const Words8 = @Vector(8, u16);

pub const pop4_lut: [16]u8 align(16) = blk: {
    var t: [16]u8 = undefined;
    for (&t, 0..) |*slot, i| slot.* = @intCast(@popCount(i));
    break :blk t;
};

pub const qword2_m0_mask: [2]Qwords2 align(32) = .{
    .{ 0, 0 },
    .{ ~@as(u64, 0), 0 },
};

pub const qword2_lanes: [4]Qwords2 align(64) = .{
    .{ 0, 0 },
    .{ ~@as(u64, 0), 0 },
    .{ 0, ~@as(u64, 0) },
    .{ ~@as(u64, 0), ~@as(u64, 0) },
};

pub const Dword4Compact = extern struct {
    c1: Dwords4,
    c2: Dwords4,
};

pub const Dword4Expand = extern struct {
    e2: Dwords4,
    e1: Dwords4,
    lanes: Dwords4,
    _pad: Dwords4,
};

pub const Word4Compact = extern struct {
    c1: u64,
    c2: u64,
};

pub const Word4Expand = extern struct {
    e2: u64,
    e1: u64,
    lanes: u64,
    _pad: u64,
};

pub const Byte8Compact = extern struct {
    c1: u64,
    c2: u64,
    c3: u64,
    count: u64,
};

pub const Byte8Expand = extern struct {
    e4: u64,
    e2: u64,
    e1: u64,
    lanes: u64,
};

fn buildCompactMask4(comptime Lane: type, comptime stage: u2, bits: usize) @Vector(4, Lane) {
    const full = ~@as(Lane, 0);
    var m: [4]Lane = .{ 0, 0, 0, 0 };
    var rank: usize = 0;
    for (0..4) |lane| {
        if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
            const travel = lane - rank;
            if (stage == 0) {
                if ((travel & 1) != 0) m[lane - (travel & 1)] = full;
            } else {
                if ((travel & 2) != 0) m[rank] = full;
            }
            rank += 1;
        }
    }
    return m;
}

fn buildExpandSuffixMask4(comptime Lane: type, comptime stage: u2, bits: usize) @Vector(4, Lane) {
    const full = ~@as(Lane, 0);
    var m: [4]Lane = .{ 0, 0, 0, 0 };
    const count: usize = @popCount(bits);
    var rank: usize = 0;
    for (0..4) |lane| {
        if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
            const dist = (4 - count) + rank - lane;
            if (stage == 0) {
                if ((dist & 2) != 0) m[lane + (dist & 1)] = full;
            } else if (stage == 1) {
                if ((dist & 1) != 0) m[lane] = full;
            } else {
                m[lane] = full;
            }
            rank += 1;
        }
    }
    return m;
}

pub const dword4_compact: [16]Dword4Compact align(64) = blk: {
    var t: [16]Dword4Compact = undefined;
    for (&t, 0..) |*row, b| {
        row.* = .{
            .c1 = buildCompactMask4(u32, 0, b),
            .c2 = buildCompactMask4(u32, 1, b),
        };
    }
    break :blk t;
};

pub const dword4_expand: [16]Dword4Expand align(64) = blk: {
    var t: [16]Dword4Expand = undefined;
    for (&t, 0..) |*row, b| {
        row.* = .{
            .e2 = buildExpandSuffixMask4(u32, 0, b),
            .e1 = buildExpandSuffixMask4(u32, 1, b),
            .lanes = buildExpandSuffixMask4(u32, 2, b),
            ._pad = .{ 0, 0, 0, 0 },
        };
    }
    break :blk t;
};

pub const word4_compact: [16]Word4Compact align(64) = blk: {
    var t: [16]Word4Compact = undefined;
    for (&t, 0..) |*row, b| {
        row.* = .{
            .c1 = @bitCast(buildCompactMask4(u16, 0, b)),
            .c2 = @bitCast(buildCompactMask4(u16, 1, b)),
        };
    }
    break :blk t;
};

pub const word4_expand: [16]Word4Expand align(64) = blk: {
    var t: [16]Word4Expand = undefined;
    for (&t, 0..) |*row, b| {
        row.* = .{
            .e2 = @bitCast(buildExpandSuffixMask4(u16, 0, b)),
            .e1 = @bitCast(buildExpandSuffixMask4(u16, 1, b)),
            .lanes = @bitCast(buildExpandSuffixMask4(u16, 2, b)),
            ._pad = 0,
        };
    }
    break :blk t;
};

fn buildCompactMask8(comptime stage: u2, bits: usize) u64 {
    var m: [8]u8 = @splat(0);
    var rank: usize = 0;
    for (0..8) |lane| {
        if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
            const travel = lane - rank;
            if (stage == 0) {
                if ((travel & 1) != 0) m[lane - (travel & 1)] = 0xff;
            } else if (stage == 1) {
                if ((travel & 2) != 0) m[lane - (travel & 3)] = 0xff;
            } else {
                if ((travel & 4) != 0) m[rank] = 0xff;
            }
            rank += 1;
        }
    }
    return @bitCast(m);
}

fn buildExpandSuffixMask8(comptime stage: u2, bits: usize) u64 {
    var m: [8]u8 = @splat(0);
    const count: usize = @popCount(bits);
    var rank: usize = 0;
    for (0..8) |lane| {
        if ((bits & (@as(usize, 1) << @intCast(lane))) != 0) {
            const dist = (8 - count) + rank - lane;
            if (stage == 0) {
                if ((dist & 4) != 0) m[lane + (dist & 3)] = 0xff;
            } else if (stage == 1) {
                if ((dist & 2) != 0) m[lane + (dist & 1)] = 0xff;
            } else if (stage == 2) {
                if ((dist & 1) != 0) m[lane] = 0xff;
            } else {
                m[lane] = 0xff;
            }
            rank += 1;
        }
    }
    return @bitCast(m);
}

pub const byte8_compact: [256]Byte8Compact align(64) = blk: {
    @setEvalBranchQuota(60_000);
    var t: [256]Byte8Compact = undefined;
    for (&t, 0..) |*row, b| {
        row.* = .{
            .c1 = buildCompactMask8(0, b),
            .c2 = buildCompactMask8(1, b),
            .c3 = buildCompactMask8(2, b),
            .count = @popCount(b),
        };
    }
    break :blk t;
};

pub const byte8_expand: [256]Byte8Expand align(64) = blk: {
    @setEvalBranchQuota(60_000);
    var t: [256]Byte8Expand = undefined;
    for (&t, 0..) |*row, b| {
        row.* = .{
            .e4 = buildExpandSuffixMask8(0, b),
            .e2 = buildExpandSuffixMask8(1, b),
            .e1 = buildExpandSuffixMask8(2, b),
            .lanes = buildExpandSuffixMask8(3, b),
        };
    }
    break :blk t;
};
