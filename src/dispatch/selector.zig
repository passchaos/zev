const std = @import("std");
const m = @import("model.zig");

pub const Cut = struct { start: usize, candidate: ?usize };

pub fn Selection(comptime n: usize) type {
    return struct {
        cuts: [n + 1]Cut = @splat(.{ .start = std.math.maxInt(usize), .candidate = null }),
        count: usize = 1,
        reasons: [n]m.Reason,

        pub fn at(self: *const @This(), len: usize) ?usize {
            var result: ?usize = null;
            for (self.cuts[0..self.count]) |cut| {
                if (cut.start > len) break;
                result = cut.candidate;
            }
            return result;
        }
    };
}

/// Pure selection: synthetic evidence yields IDs only, never function pointers.
pub fn select(comptime n: usize, candidates: [n]m.Candidate, host: m.Evidence, policy: m.Policy) error{UnavailableProfile}!Selection(n) {
    var result: Selection(n) = undefined;
    var enabled: [n]bool = @splat(false);
    var starts: [n]usize = @splat(0);
    var found_required = policy.require == null;
    for (candidates, 0..) |candidate, i| {
        result.reasons[i] = m.eligible(candidate, host, policy);
        if (result.reasons[i] != .eligible) continue;
        if (policy.require) |required| {
            if (required != candidate.profile) {
                result.reasons[i] = .lower_priority;
                continue;
            }
            found_required = true;
            enabled[i] = true;
            starts[i] = candidate.requires_len;
        } else if (policy.pick == .planned) {
            if (candidate.prefer_from) |preferred| {
                enabled[i] = true;
                starts[i] = @max(preferred, candidate.requires_len);
            } else result.reasons[i] = .unplanned;
        } else {
            enabled[i] = true;
            starts[i] = candidate.requires_len;
        }
    }
    if (!found_required) return error.UnavailableProfile;
    var boundaries: [n + 1]usize = @splat(std.math.maxInt(usize));
    boundaries[0] = 0;
    var boundary_count: usize = 1;
    for (enabled, starts) |use, start| if (use) {
        var exists = false;
        for (boundaries[0..boundary_count]) |b| if (b == start) {
            exists = true;
            break;
        };
        if (!exists) {
            boundaries[boundary_count] = start;
            boundary_count += 1;
        }
    };
    std.mem.sort(usize, boundaries[0..boundary_count], {}, std.sort.asc(usize));
    result.count = 0;
    result.cuts = @splat(.{ .start = std.math.maxInt(usize), .candidate = null });
    for (boundaries[0..boundary_count]) |boundary| {
        var winner: ?usize = null;
        for (enabled, starts, 0..) |use, start, i| if (use and start <= boundary) {
            winner = i;
            break;
        };
        if (result.count != 0 and result.cuts[result.count - 1].candidate == winner) continue;
        result.cuts[result.count] = .{ .start = boundary, .candidate = winner };
        result.count += 1;
    }
    return result;
}

/// Binding is a separate operation used only after a real host was validated.
pub fn Routes(comptime Entry: type, comptime n: usize) type {
    return struct {
        entries: [n + 1]Entry,
        starts: [n + 1]usize,
        count: usize,

        pub fn bind(selection: Selection(n), base: Entry, candidates: [n]Entry) @This() {
            var result: @This() = undefined;
            result.count = selection.count;
            const last = selection.cuts[selection.count - 1].candidate;
            for (0..n + 1) |i| {
                const cut = if (i < selection.count) selection.cuts[i] else Cut{ .start = std.math.maxInt(usize), .candidate = last };
                result.starts[i] = cut.start;
                result.entries[i] = if (comptime n == 0) base else if (cut.candidate) |c| candidates[c] else base;
            }
            return result;
        }

        pub inline fn function(self: *const @This(), len: usize) Entry {
            return self.search(0, n + 1, len);
        }

        inline fn search(self: *const @This(), comptime low: usize, comptime high: usize, len: usize) Entry {
            if (high - low == 1) return self.entries[low];
            const mid = (low + high) / 2;
            return if (len < self.starts[mid]) self.search(low, mid, len) else self.search(mid, high, len);
        }
    };
}
