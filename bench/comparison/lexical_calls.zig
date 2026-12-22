const std = @import("std");
const text = @import("text");
const config = @import("comparison_config");

extern fn zev_hwy_means_static([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) usize;
extern fn zev_hwy_means_dynamic([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) usize;
extern fn zev_hwy_means_native([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) usize;
extern fn zev_fs_means_static([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) usize;
extern fn zev_fs_means_dynamic([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) usize;
extern fn zev_native_means_batch([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize, usize) usize;
extern fn zev_native_fixed8_means_batch([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize, usize) usize;
pub extern fn zev_fs_prepare() void;
pub extern fn zev_hwy_target() [*:0]const u8;

pub const Mode = enum { scalar_inline, fixed8_inline, baseline_inline, baseline_object, specialized_object, plan_baseline, plan_available, plan_planned, native_inline, highway_static, highway_dynamic, highway_native, fearless_static, fearless_dynamic, native_fixed8 };
pub const modes = std.enums.values(Mode)[0..if (config.lexical_replay) 15 else 14];
pub const Entry = *const fn ([*]const u16, usize, [*]const u32, usize, usize, [*]f32, usize) callconv(.c) usize;

pub const Input = struct { words: []const u16, tokens: []const u32, width: usize };
pub const Calls = struct {
    baseline: text.Plan,
    available: text.Plan,
    planned: text.Plan,
    base_entry: Entry,
    extra_entry: Entry,

    pub inline fn one(self: *const Calls, comptime mode: Mode, input: Input, output: []f32) usize {
        const w = input.words;
        const t = input.tokens;
        return switch (mode) {
            .scalar_inline => text.direct.scalar(w, t, input.width, output),
            .fixed8_inline => text.direct.fixed8(w, t, input.width, output),
            .baseline_inline => text.direct.lexicalMeans(w, t, input.width, output),
            .baseline_object => self.base_entry(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .specialized_object => self.extra_entry(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .plan_baseline => self.baseline.lexicalMeans(w, t, input.width, output),
            .plan_available => self.available.lexicalMeans(w, t, input.width, output),
            .plan_planned => self.planned.lexicalMeans(w, t, input.width, output),
            .highway_static => zev_hwy_means_static(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .highway_dynamic => zev_hwy_means_dynamic(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .highway_native => zev_hwy_means_native(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .fearless_static => zev_fs_means_static(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .fearless_dynamic => zev_fs_means_dynamic(w.ptr, w.len, t.ptr, t.len, input.width, output.ptr, output.len),
            .native_inline, .native_fixed8 => unreachable,
        };
    }

    pub fn batch(self: *const Calls, mode: Mode, input: Input, output: []f32, iterations: usize) usize {
        var result: usize = 0;
        switch (mode) {
            .native_inline => return zev_native_means_batch(input.words.ptr, input.words.len, input.tokens.ptr, input.tokens.len, input.width, output.ptr, output.len, iterations),
            .native_fixed8 => return zev_native_fixed8_means_batch(input.words.ptr, input.words.len, input.tokens.ptr, input.tokens.len, input.width, output.ptr, output.len, iterations),
            inline else => |selected| for (0..iterations) |_| {
                // Memory clobbers keep each inline call's input reads and output writes.
                std.mem.doNotOptimizeAway(input.words.ptr);
                std.mem.doNotOptimizeAway(input.tokens.ptr);
                result +%= self.one(selected, input, output);
                std.mem.doNotOptimizeAway(output.ptr);
            },
        }
        return result;
    }
};
