const count = @import("count");

pub fn countCodepoints(text: []const u8) usize {
    return if (@import("kernel_options").neon) count.countOptimized(text) else count.countStarts(text);
}
