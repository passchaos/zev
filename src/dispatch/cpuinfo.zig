const std = @import("std");
const m = @import("model.zig");
const rules = @import("feature_rules.zig");

fn number(value: []const u8) !usize {
    if (value.len == 0) return error.InvalidCpuInfo;
    for (value) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidCpuInfo;
    return std.fmt.parseInt(usize, value, 10) catch error.InvalidCpuInfo;
}

/// Linux's sorted online CPU list, expanded incrementally without allocation.
const CpuList = struct {
    remaining: []const u8,
    current: usize = 0,
    end: usize = 0,
    active: bool = false,
    previous_end: ?usize = null,

    fn next(self: *CpuList) !?usize {
        if (!self.active) {
            if (self.remaining.len == 0) return null;
            const comma = std.mem.indexOfScalar(u8, self.remaining, ',');
            const token = self.remaining[0 .. comma orelse self.remaining.len];
            if (comma) |index| {
                if (index + 1 == self.remaining.len) return error.InvalidCpuInfo;
                self.remaining = self.remaining[index + 1 ..];
            } else self.remaining = "";
            if (std.mem.indexOfScalar(u8, token, '-')) |dash| {
                self.current = try number(token[0..dash]);
                self.end = try number(token[dash + 1 ..]);
            } else {
                self.current = try number(token);
                self.end = self.current;
            }
            if (self.current > self.end) return error.InvalidCpuInfo;
            if (self.previous_end) |previous| if (self.current <= previous) return error.InvalidCpuInfo;
            self.previous_end = self.end;
            self.active = true;
        }
        const result = self.current;
        if (self.current == self.end) self.active = false else self.current += 1;
        return result;
    }
};

const Record = struct {
    id: ?usize = null,
    flags: bool = false,

    fn finish(self: *Record, count: *usize) !void {
        if (self.id != null) {
            if (!self.flags) return error.InvalidCpuInfo;
            count.* += 1;
        }
        self.* = .{};
    }
};

/// Every processor must have exactly one flags record. When provided, online
/// IDs must match the records exactly; partial topology never grants permission.
pub fn intersectCpuFlags(reader: *std.Io.Reader, common: *m.Features, online: ?[]const u8) !usize {
    var cpus: CpuList = .{ .remaining = std.mem.trim(u8, online orelse "", " \t\r\n") };
    var record: Record = .{};
    var previous_id: ?usize = null;
    var count: usize = 0;
    while (try reader.takeDelimiter('\n')) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) {
            try record.finish(&count);
            continue;
        }
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse {
            if (std.mem.startsWith(u8, line, "flags") or std.mem.startsWith(u8, line, "processor")) return error.InvalidCpuInfo;
            continue;
        };
        const key = std.mem.trim(u8, line[0..colon], " \t");
        const value = std.mem.trim(u8, line[colon + 1 ..], " \t\r");
        if (std.mem.eql(u8, key, "processor")) {
            try record.finish(&count);
            const id = try number(value);
            if (previous_id) |previous| if (id <= previous) return error.InvalidCpuInfo;
            previous_id = id;
            if (online != null) {
                const expected = try cpus.next() orelse return error.IncompleteCpuSnapshot;
                if (id != expected) return error.IncompleteCpuSnapshot;
            }
            record.id = id;
        } else if (std.mem.eql(u8, key, "flags")) {
            if (record.id == null or record.flags) return error.InvalidCpuInfo;
            var flags: m.Features = .empty;
            var tokens = std.mem.tokenizeAny(u8, value, " \t\r");
            while (tokens.next()) |token| for (rules.x86) |rule| if (std.mem.eql(u8, token, rule.linux)) {
                flags.addFeature(@intFromEnum(rule.feature));
            };
            for (rules.x86) |rule| if (!flags.isEnabled(@intFromEnum(rule.feature))) {
                common.removeFeature(@intFromEnum(rule.feature));
            };
            record.flags = true;
        }
    }
    try record.finish(&count);
    if (online != null and try cpus.next() != null) return error.IncompleteCpuSnapshot;
    return count;
}
