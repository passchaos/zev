const std = @import("std");
const compact_x86 = @import("ops/compact_x86.zig");

/// The descriptor is part of the type identity, even for equal lane counts.
pub fn Of(comptime D: type) type {
    return struct {
        const Self = @This();
        // LLVM packs these x86 byte predicates with lane zero at the low bit.
        const native_bits = compact_x86.supported(D.T, D.N);
        lanes: @Vector(D.N, bool),

        pub inline fn splat(value: bool) Self {
            return .{ .lanes = @splat(value) };
        }

        pub inline fn fromBits(bits: u64) Self {
            if (!@inComptime() and comptime native_bits)
                return .{ .lanes = @bitCast(@as(@Int(.unsigned, D.N), @truncate(bits))) };
            @setEvalBranchQuota(10_000);
            var lanes: @Vector(D.N, bool) = undefined;
            inline for (0..D.N) |i| lanes[i] = bits & (@as(u64, 1) << i) != 0;
            return .{ .lanes = lanes };
        }

        /// Lane zero is the low bit. Bits beyond the descriptor width are zero.
        pub inline fn toBits(self: Self) u64 {
            if (!@inComptime() and comptime native_bits)
                return @as(@Int(.unsigned, D.N), @bitCast(self.lanes));
            @setEvalBranchQuota(10_000);
            var bits: u64 = 0;
            inline for (0..D.N) |i| bits |= @as(u64, @intFromBool(self.lanes[i])) << i;
            return bits;
        }

        pub inline fn andWith(self: Self, other: Self) Self {
            return .{ .lanes = self.lanes & other.lanes };
        }

        pub inline fn orWith(self: Self, other: Self) Self {
            return .{ .lanes = self.lanes | other.lanes };
        }

        pub inline fn xorWith(self: Self, other: Self) Self {
            return .{ .lanes = self.lanes ^ other.lanes };
        }

        pub inline fn invert(self: Self) Self {
            return .{ .lanes = !self.lanes };
        }

        pub inline fn count(self: Self) usize {
            return std.simd.countTrues(self.lanes);
        }

        pub inline fn first(self: Self) ?usize {
            // Avoid std.simd's ?u0 index for a single lane on Zig 0.16/LLVM.
            if (comptime D.N == 1) return if (self.lanes[0]) 0 else null;
            if (std.simd.firstTrue(self.lanes)) |lane| return @intCast(lane);
            return null;
        }

        pub inline fn any(self: Self) bool {
            return @reduce(.Or, self.lanes);
        }

        pub inline fn all(self: Self) bool {
            return @reduce(.And, self.lanes);
        }

        /// Value selection evaluates both inputs; it is not short circuiting.
        pub inline fn select(self: Self, yes: D.V, no: D.V) D.V {
            return @select(D.T, self.lanes, yes, no);
        }
    };
}
