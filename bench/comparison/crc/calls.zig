const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");
pub const Kind = @import("bank.zig").Kind;
pub const Mode = enum { scalar_inline, baseline_inline, baseline_object, specialized_object, plan_baseline, plan_available, plan_planned, native_inline, highway_static, highway_dynamic, highway_native, vort };
pub const modes = std.enums.values(Mode)[0..if (config.has_vort) 12 else 11];
pub const Entry = *const fn (u32, [*]const u8, usize) callconv(.c) u32;
extern fn zev_hwy_crc_static(u32, [*]const u8, usize, u32) u32;
extern fn zev_hwy_crc_dynamic(u32, [*]const u8, usize, u32) u32;
extern fn zev_hwy_crc_native(u32, [*]const u8, usize, u32) u32;
extern fn zev_native_crc_batch(u32, [*]const u8, usize, u32, usize) usize;
extern fn zev_vort_crc_batch(u32, [*]const u8, usize, Kind, usize) usize;
pub extern fn zev_hwy_crc_target() [*:0]const u8;
extern fn zev_crc_base_ieee(u32, [*]const u8, usize) u32;
extern fn zev_crc_base_castagnoli(u32, [*]const u8, usize) u32;

pub const Calls = struct {
    baseline: text.Plan,
    available: text.Plan,
    planned: text.Plan,
    base_entry: [2]Entry = undefined,
    extra_entry: [2]Entry = undefined,

    pub fn retarget(self: *Calls, length: usize) void {
        if (comptime text.Manifest.mode == .runtime) {
            self.base_entry = .{ self.baseline.route_0.function(length), self.baseline.route_1.function(length) };
            self.extra_entry = .{ self.available.route_0.function(length), self.available.route_1.function(length) };
        } else {
            self.base_entry = .{ &zev_crc_base_ieee, &zev_crc_base_castagnoli };
            self.extra_entry = self.base_entry;
        }
    }
    pub fn scalar(kind: Kind, previous: u32, bytes: []const u8) u32 {
        return if (kind == .ieee) text.direct.scalarIeee(previous, bytes) else text.direct.scalarCastagnoli(previous, bytes);
    }
    pub inline fn one(self: *const Calls, comptime mode: Mode, kind: Kind, previous: u32, bytes: []const u8) u32 {
        return switch (mode) {
            .scalar_inline => scalar(kind, previous, bytes),
            .baseline_inline => if (kind == .ieee) text.direct.ieee(previous, bytes) else text.direct.castagnoli(previous, bytes),
            .baseline_object => self.base_entry[@intFromEnum(kind)](previous, bytes.ptr, bytes.len),
            .specialized_object => self.extra_entry[@intFromEnum(kind)](previous, bytes.ptr, bytes.len),
            .plan_baseline => if (kind == .ieee) self.baseline.ieee(previous, bytes) else self.baseline.castagnoli(previous, bytes),
            .plan_available => if (kind == .ieee) self.available.ieee(previous, bytes) else self.available.castagnoli(previous, bytes),
            .plan_planned => if (kind == .ieee) self.planned.ieee(previous, bytes) else self.planned.castagnoli(previous, bytes),
            .highway_static => zev_hwy_crc_static(previous, bytes.ptr, bytes.len, @intFromEnum(kind)),
            .highway_dynamic => zev_hwy_crc_dynamic(previous, bytes.ptr, bytes.len, @intFromEnum(kind)),
            .highway_native => zev_hwy_crc_native(previous, bytes.ptr, bytes.len, @intFromEnum(kind)),
            .native_inline, .vort => unreachable,
        };
    }
    pub fn batch(self: *const Calls, mode: Mode, kind: Kind, previous: u32, bytes: []const u8, iterations: usize) usize {
        var result: usize = 0;
        switch (mode) {
            .native_inline => return zev_native_crc_batch(previous, bytes.ptr, bytes.len, @intFromEnum(kind), iterations),
            .vort => return zev_vort_crc_batch(previous, bytes.ptr, bytes.len, kind, iterations),
            inline else => |selected| for (0..iterations) |_| {
                std.mem.doNotOptimizeAway(bytes.ptr);
                result += self.one(selected, kind, previous, bytes);
            },
        }
        return result;
    }
};
