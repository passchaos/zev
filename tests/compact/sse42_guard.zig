const std = @import("std");
const builtin = @import("builtin");
const z = @import("zev");

fn check128BitCompactExpandEdges(
    comptime T: type,
    comptime lanes: usize,
    mapping: []align(std.heap.page_size_min) u8,
    page: usize,
    bits: u16,
) !void {
    const D = z.Block(T, .{ .fixed = lanes });
    const U = @Int(.unsigned, @bitSizeOf(T));
    const page_elems = page / @sizeOf(T);
    const cells: []U = @ptrCast(@alignCast(mapping));
    const sentinel: U = switch (@bitSizeOf(T)) {
        8 => 0xa5,
        16 => 0xa55a,
        32 => 0xa55a_5aa5,
        64 => 0xa55a_5aa5_c33c_3cc3,
        else => unreachable,
    };
    const fill_bits: U = switch (T) {
        f32 => 0x7f81_2345, // sNaN payload
        f64 => 0x7ff0_1234_5678_9abc, // sNaN payload
        else => sentinel ^ 0x3c,
    };
    var input_bits: [lanes]U = undefined;
    for (&input_bits, 0..) |*slot, i| {
        slot.* = switch (T) {
            f32 => switch (i) {
                0 => 0x8000_0000, // -0.0
                1 => 0x7fc1_2345, // qNaN
                2 => 0x7f81_6789, // sNaN
                else => 0xff80_0000, // -inf
            },
            f64 => if (i == 0) 0x8000_0000_0000_0000 else 0x7ff8_1234_5678_9abc,
            else => @truncate((@as(u64, i) +% 1) *% 0x9e37_79b9_7f4a_7c15),
        };
    }

    const mask = D.Mask.fromBits(bits);
    const count: usize = @popCount(bits);
    var exp_compact: [lanes]U = @splat(0);
    var exp_expand: [lanes]U = @splat(fill_bits);
    var rank: usize = 0;
    for (0..lanes) |lane| {
        if ((bits & (@as(u16, 1) << @intCast(lane))) == 0) continue;
        exp_compact[rank] = input_bits[lane];
        exp_expand[lane] = input_bits[rank];
        rank += 1;
    }

    const input: D.V = @bitCast(input_bits);
    const fill: T = @bitCast(fill_bits);
    const reg_comp: [lanes]U = @bitCast(D.compress(mask, input));
    try std.testing.expectEqualSlices(U, &exp_compact, &reg_comp);
    const reg_exp: [lanes]U = @bitCast(D.expand(mask, input, fill));
    try std.testing.expectEqualSlices(U, &exp_expand, &reg_exp);

    // Page 0: PROT_NONE, Page 1: RW, Page 2: PROT_READ, Page 3: RW, Page 4: PROT_NONE
    // 1. compressStore at leading PROT_NONE edge (page 1 start) and trailing PROT_READ edge (page 1 end, roomy slice crossing into page 2 PROT_READ!)
    const dst_lead = cells[page_elems..][0..lanes];
    @memset(dst_lead, sentinel);
    try std.testing.expectEqual(count, D.compressStore(@ptrCast(dst_lead), mask, input));
    try std.testing.expectEqualSlices(U, exp_compact[0..count], dst_lead[0..count]);
    for (dst_lead[count..]) |w| try std.testing.expectEqual(sentinel, w);

    // Roomy slice starting at (2*page_elems - count) of length `lanes`: elements 0..count are in RW page 1,
    // elements count..lanes cross into PROT_READ page 2 (so any store overhang past count segfaults!).
    const dst_ro_edge = cells[2 * page_elems - count ..][0..lanes];
    cells[2 * page_elems - count - 1] = sentinel;
    @memset(cells[2 * page_elems - count .. 2 * page_elems], ~sentinel);
    try std.testing.expectEqual(count, D.compressStore(@ptrCast(dst_ro_edge), mask, input));
    try std.testing.expectEqualSlices(U, exp_compact[0..count], dst_ro_edge[0..count]);
    try std.testing.expectEqual(sentinel, cells[2 * page_elems - count - 1]);

    // Trailing PROT_NONE edge (page 3 end): exact slice [0..count] and empty mask into PROT_NONE page 4
    const dst_trail = cells[4 * page_elems - count .. 4 * page_elems];
    cells[4 * page_elems - count - 1] = sentinel;
    try std.testing.expectEqual(count, D.compressStore(@ptrCast(dst_trail), mask, input));
    try std.testing.expectEqualSlices(U, exp_compact[0..count], dst_trail);
    try std.testing.expectEqual(sentinel, cells[4 * page_elems - count - 1]);
    if (count == 0) {
        const dst_none = cells[4 * page_elems ..][0..lanes];
        try std.testing.expectEqual(@as(usize, 0), D.compressStore(@ptrCast(dst_none), mask, input));
    }

    // 2. expandLoad at leading PROT_NONE edge (page 1 start) and trailing PROT_NONE edge (page 3 end, roomy slice crossing into page 4 PROT_NONE)
    const src_lead = cells[page_elems..][0..count];
    @memcpy(src_lead, input_bits[0..count]);
    const src_trail = cells[4 * page_elems - count ..][0..count];
    @memcpy(src_trail, input_bits[0..count]);
    const src_trail_roomy = cells[4 * page_elems - count ..][0..lanes];
    for ([_][]const U{ src_lead, src_trail, src_trail_roomy }) |src_u| {
        const src_t: []const T = @ptrCast(src_u);
        std.mem.doNotOptimizeAway(src_t.ptr);
        const loaded: [lanes]U = @bitCast(D.expandLoad(src_t, mask, fill));
        try std.testing.expectEqualSlices(U, &exp_expand, &loaded);
    }
}

test "128-bit compressStore and expandLoad respect leading trailing PROT_NONE and roomy PROT_READ suffix across all 10 types" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 5, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + 2 * page)), page, .{ .READ = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + 3 * page)), page, .{ .READ = true, .WRITE = true }));

    const shapes = .{
        .{ u8, 8 },  .{ i8, 8 },  .{ u8, 16 }, .{ i8, 16 },
        .{ u16, 8 }, .{ i16, 8 }, .{ u32, 4 }, .{ i32, 4 },
        .{ f32, 4 }, .{ u64, 2 }, .{ i64, 2 }, .{ f64, 2 },
    };
    inline for (shapes) |shape| {
        const T = shape[0];
        const lanes = shape[1];
        if (lanes <= 8) {
            for (0..(@as(usize, 1) << lanes)) |b| {
                try check128BitCompactExpandEdges(T, lanes, mapping, page, @intCast(b));
            }
        } else {
            // All 81 (c_lo, c_hi) group population counts + rotated positions + boundary masks.
            for (0..9) |c_lo| for (0..9) |c_hi| {
                const lo_base: u8 = @truncate((@as(u16, 1) << @intCast(c_lo)) - 1);
                const hi_base: u8 = @truncate((@as(u16, 1) << @intCast(c_hi)) - 1);
                for (0..4) |rot| {
                    const lo = std.math.rotl(u8, lo_base, rot * 2 + c_hi);
                    const hi = std.math.rotl(u8, hi_base, rot * 3 + c_lo);
                    const bits: u16 = @as(u16, lo) | (@as(u16, hi) << 8);
                    try check128BitCompactExpandEdges(T, lanes, mapping, page, bits);
                }
            };
            for (0..16) |bit| {
                try check128BitCompactExpandEdges(T, lanes, mapping, page, @as(u16, 1) << @intCast(bit));
                try check128BitCompactExpandEdges(T, lanes, mapping, page, ~(@as(u16, 1) << @intCast(bit)));
            }
        }
    }
}

test "filterInto respects leading trailing PROT_NONE and roomy PROT_READ suffix across all 10 types" {
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const page = std.heap.pageSize();
    const mapping = try std.posix.mmap(null, page * 6, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    defer std.posix.munmap(mapping);
    // Page 1: src RW, Page 3: dst RW, Page 4: dst suffix PROT_READ (catches any store overhang past written!)
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + 3 * page)), page, .{ .READ = true, .WRITE = true }));
    try std.testing.expectEqual(@as(c_int, 0), std.c.mprotect(@ptrCast(@alignCast(mapping.ptr + 4 * page)), page, .{ .READ = true }));

    const AllTypes = .{ u8, i8, u16, i16, u32, i32, f32, u64, i64, f64 };
    inline for (AllTypes) |T| {
        const U = @Int(.unsigned, @bitSizeOf(T));
        const N = 16 / @sizeOf(T);
        const page_elems = page / @sizeOf(T);
        const cells: []T = @ptrCast(@alignCast(mapping));
        const cells_u: []U = @ptrCast(@alignCast(mapping));
        const sentinel: U = switch (@bitSizeOf(T)) {
            8 => 0xa5,
            16 => 0xa55a,
            32 => 0xa55a_5aa5,
            64 => 0xa55a_5aa5_c33c_3cc3,
            else => unreachable,
        };
        const pred = struct {
            fn call(comptime D: type, v: D.V) D.Mask {
                const thresh: T = switch (T) {
                    u8, u16, u32, u64 => 100,
                    i8, i16, i32, i64 => 0,
                    f32, f64 => 0.0,
                    else => unreachable,
                };
                return D.gt(v, D.splat(thresh));
            }
        }.call;

        const lengths = [_]usize{ 0, 1, 2, 3, N - 1, N, N + 1, 4 * N - 1, 4 * N, 4 * N + 1, 8 * N, 12 * N + 3, 20 * N + 5 };
        for (lengths) |len| {
            if (len > page_elems / 2) continue;
            // Densities: 0 (0%), 1 (sparse ~10%), 2 (medium ~50%), 3 (dense ~90%), 4 (100%)
            for (0..5) |mode| {
                for ([_]bool{ false, true }) |src_at_end| {
                    const src = if (src_at_end) cells[2 * page_elems - len .. 2 * page_elems] else cells[page_elems..][0..len];
                    var expected: [512]U = undefined;
                    var hit_idx: [512]usize = undefined;
                    var total_hits: usize = 0;
                    for (src, 0..) |*slot, i| {
                        const keep = switch (mode) {
                            0 => false,
                            1 => (i % 11) == 3,
                            2 => ((i * 7 + 3) % 5) < 3,
                            3 => (i % 9) != 4,
                            4 => true,
                            else => unreachable,
                        };
                        const val: T = switch (T) {
                            u8, u16, u32, u64 => if (keep) @intCast(101 + (i % 120)) else @intCast(i % 100),
                            i8, i16, i32, i64 => if (keep) @intCast(1 + (i % 120)) else -@as(T, @intCast(i % 120)),
                            f32 => if (keep) @floatFromInt(1 + (i % 120)) else if (i % 2 == 0) -0.0 else @bitCast(@as(u32, 0x7fc1_2345)),
                            f64 => if (keep) @floatFromInt(1 + (i % 120)) else if (i % 2 == 0) -0.0 else @bitCast(@as(u64, 0x7ff8_1234_5678_9abc)),
                            else => unreachable,
                        };
                        slot.* = val;
                        if (keep) {
                            expected[total_hits] = @bitCast(val);
                            hit_idx[total_hits] = i;
                            total_hits += 1;
                        }
                    }
                    std.mem.doNotOptimizeAway(src.ptr);

                    // Test roomy dst where dst[0..total_hits] ends right at the end of RW page 3,
                    // and dst[total_hits .. total_hits + 8*N] crosses into PROT_READ page 4!
                    const roomy_cap = total_hits + 8 * N;
                    const dst_ro = cells[4 * page_elems - total_hits ..][0..roomy_cap];
                    cells_u[4 * page_elems - total_hits - 1] = sentinel;
                    const res_ro = z.filterInto(T, src, dst_ro, pred);
                    try std.testing.expectEqual(z.FilterResult{ .consumed = len, .written = total_hits }, res_ro);
                    const dst_ro_u: []const U = @ptrCast(dst_ro[0..total_hits]);
                    try std.testing.expectEqualSlices(U, expected[0..total_hits], dst_ro_u);
                    try std.testing.expectEqual(sentinel, cells_u[4 * page_elems - total_hits - 1]);

                    // Test capacity-limited resume at trailing PROT_NONE edge (page 2->3 start and page 3->4 end)
                    for ([_]usize{ 0, 1, total_hits / 2, total_hits }) |cap| {
                        if (cap > total_hits) continue;
                        const dst_exact = cells[4 * page_elems - cap .. 4 * page_elems];
                        cells_u[4 * page_elems - cap - 1] = sentinel;
                        const r1 = z.filterInto(T, src, dst_exact, pred);
                        const want_cons = if (cap == total_hits) len else hit_idx[cap];
                        try std.testing.expectEqual(z.FilterResult{ .consumed = want_cons, .written = cap }, r1);
                        try std.testing.expectEqualSlices(U, expected[0..cap], @as([]const U, @ptrCast(dst_exact)));
                        try std.testing.expectEqual(sentinel, cells_u[4 * page_elems - cap - 1]);
                    }
                }
            }
        }
    }
}
