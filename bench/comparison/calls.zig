const std = @import("std");
const text = @import("text");

pub extern fn zev_hwy_static([*]const u8, usize) usize;
pub extern fn zev_hwy_dynamic([*]const u8, usize) usize;
pub extern fn zev_hwy_native([*]const u8, usize) usize;
pub extern fn zev_hwy_target() [*:0]const u8;
pub extern fn zev_fs_prepare() void;
pub extern fn zev_fs_static([*]const u8, usize) usize;
pub extern fn zev_fs_dynamic([*]const u8, usize) usize;
pub extern fn zev_native_batch([*]const u8, usize, usize) usize;

pub const Mode = enum { scalar_inline, fixed32_inline, baseline_inline, baseline_object, specialized_object, plan_baseline, plan_available, plan_planned, native_inline, highway_static, highway_dynamic, highway_native, fearless_static, fearless_dynamic };
pub const modes = std.enums.values(Mode);
pub const Entry = *const fn ([*]const u8, usize) callconv(.c) usize;

pub const Calls = struct {
    baseline: text.Plan,
    available: text.Plan,
    planned: text.Plan,
    base_entry: Entry,
    extra_entry: Entry,

    pub inline fn one(self: *const Calls, comptime selected: Mode, bytes: []const u8) usize {
        return switch (selected) {
            .scalar_inline => text.direct.scalarCount(bytes),
            .fixed32_inline => text.direct.fixed32(bytes),
            .baseline_inline => text.direct.countStarts(bytes),
            .baseline_object => self.base_entry(bytes.ptr, bytes.len),
            .specialized_object => self.extra_entry(bytes.ptr, bytes.len),
            .plan_baseline => self.baseline.countStarts(bytes),
            .plan_available => self.available.countStarts(bytes),
            .plan_planned => self.planned.countStarts(bytes),
            .highway_static => zev_hwy_static(bytes.ptr, bytes.len),
            .highway_dynamic => zev_hwy_dynamic(bytes.ptr, bytes.len),
            .highway_native => zev_hwy_native(bytes.ptr, bytes.len),
            .fearless_static => zev_fs_static(bytes.ptr, bytes.len),
            .fearless_dynamic => zev_fs_dynamic(bytes.ptr, bytes.len),
            .native_inline => unreachable,
        };
    }

    pub fn batch(self: *const Calls, mode: Mode, bytes: []const u8, iterations: usize) usize {
        if (mode == .native_inline) return zev_native_batch(bytes.ptr, bytes.len, iterations);
        var result: usize = 0;
        switch (mode) {
            inline else => |selected| for (0..iterations) |_| {
                // The pointer barrier includes a memory clobber. Inline kernels
                // must read the data on every iteration, just like foreign calls.
                std.mem.doNotOptimizeAway(bytes.ptr);
                result +%= self.one(selected, bytes);
            },
        }
        return result;
    }
};
