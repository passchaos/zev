const std = @import("std");
const one = @import("one");
const experiment = @import("experiment");
pub const Mode = enum { baseline_inline, baseline_object, specialized_object, single_plan, plan_baseline, plan_available, plan_planned, native_inline };
pub const modes = std.enums.values(Mode);
pub const Host = @TypeOf(experiment.probe(undefined));
pub const Entry = *const fn ([*]const u8, usize, [*]const u8, usize, [*]const u32, usize, [*]u8, usize) callconv(.c) usize;
extern fn zev_huffman_base([*]const u8, usize, [*]const u8, usize, [*]const u32, usize, [*]u8, usize) usize;
extern fn zev_huffman_native_batch([*]const u8, usize, [*]const u8, usize, [*]const u32, usize, [*]u8, usize, usize) usize;
pub const Input = struct { weights: []const u8, streams: []const u8, lengths: []const u32 };

pub const Calls = struct {
    single: one.Plan,
    baseline: experiment.Plan,
    available: experiment.Plan,
    planned: experiment.Plan,
    base_entry: Entry,
    extra_entry: Entry,

    pub fn init(host: Host, length: usize, baseline: experiment.Plan) !Calls {
        const single = try one.resolveWith(host, .{ .pick = .available });
        const available = try experiment.resolveWith(host, .{ .pick = .available });
        const planned = try experiment.resolveWith(host, .{});
        return .{
            .single = single,
            .baseline = baseline,
            .available = available,
            .planned = planned,
            .base_entry = if (comptime experiment.Manifest.mode == .runtime) baseline.route_0.function(length) else &zev_huffman_base,
            .extra_entry = if (comptime experiment.Manifest.mode == .runtime) available.route_0.function(length) else &zev_huffman_base,
        };
    }
    inline fn call(self: *const Calls, comptime mode: Mode, input: Input, output: []u8) usize {
        return switch (mode) {
            .baseline_inline => one.direct.huffman(input.weights, input.streams, input.lengths, output),
            .baseline_object => self.base_entry(input.weights.ptr, input.weights.len, input.streams.ptr, input.streams.len, input.lengths.ptr, input.lengths.len, output.ptr, output.len),
            .specialized_object => self.extra_entry(input.weights.ptr, input.weights.len, input.streams.ptr, input.streams.len, input.lengths.ptr, input.lengths.len, output.ptr, output.len),
            .single_plan => self.single.huffman(input.weights, input.streams, input.lengths, output),
            .plan_baseline => self.baseline.huffman(input.weights, input.streams, input.lengths, output),
            .plan_available => self.available.huffman(input.weights, input.streams, input.lengths, output),
            .plan_planned => self.planned.huffman(input.weights, input.streams, input.lengths, output),
            .native_inline => unreachable,
        };
    }
    pub fn batch(self: *const Calls, mode: Mode, input: Input, output: []u8, iterations: usize) usize {
        if (mode == .native_inline) return zev_huffman_native_batch(input.weights.ptr, input.weights.len, input.streams.ptr, input.streams.len, input.lengths.ptr, input.lengths.len, output.ptr, output.len, iterations);
        var result: usize = 0;
        switch (mode) {
            inline else => |selected| for (0..iterations) |_| {
                std.mem.doNotOptimizeAway(input.weights.ptr);
                std.mem.doNotOptimizeAway(input.streams.ptr);
                result += self.call(selected, input, output);
                std.mem.doNotOptimizeAway(output.ptr);
            },
        }
        return result;
    }
};
