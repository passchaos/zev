const std = @import("std");
const counter = @import("counter");

pub const panic = std.debug.simple_panic;

/// This object is compiled for the build host CPU and is a host-only benchmark.
export fn zev_native_batch(bytes: [*]const u8, len: usize, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(bytes);
        result +%= counter.countOptimized(bytes[0..len]);
    }
    return result;
}

export fn zev_native_trace_batch(pointers: [*]const [*]const u8, lengths: [*]const usize, count: usize, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| for (0..count) |index| {
        const bytes = pointers[index];
        std.mem.doNotOptimizeAway(bytes);
        result +%= counter.countOptimized(bytes[0..lengths[index]]);
    };
    return result;
}
