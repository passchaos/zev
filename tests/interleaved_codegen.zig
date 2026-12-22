const std = @import("std");
const z = @import("zev");

fn Kernel(comptime T: type, comptime bytes: usize, comptime channels: usize) type {
    return struct {
        noinline fn run(src: [*]const T, dst: [*]T) callconv(.c) void {
            const D = z.Block(T, .{ .fixed = bytes / @sizeOf(T) });
            var planes = D.loadInterleaved(channels, src[0 .. D.N * channels]);
            std.mem.swap(D.V, &planes[0], &planes[channels - 1]);
            D.storeInterleaved(channels, dst[0 .. D.N * channels], planes);
        }
    };
}

pub fn main() void {
    comptime {
        for (.{ u8, u16, u32, u64 }) |T| {
            for (.{ 8, 16 }) |bytes| {
                if (bytes == 8 and @sizeOf(T) == 8) continue;
                for (.{ 2, 3, 4 }) |channels| {
                    @export(&Kernel(T, bytes, channels).run, .{ .name = std.fmt.comptimePrint("zev_layout_{s}_{d}_{d}", .{ @typeName(T), bytes, channels }) });
                }
            }
        }
    }
    inline for (.{ u8, u16, u32, u64 }) |T| {
        inline for (.{ 8, 16 }) |bytes| {
            if (comptime bytes == 8 and @sizeOf(T) == 8) continue;
            inline for (.{ 2, 3, 4 }) |channels| {
                const elements = bytes / @sizeOf(T) * channels;
                var input: [elements]T = undefined;
                for (&input, 0..) |*value, i| value.* = @intCast(i + 1);
                var output: [elements]T = undefined;
                Kernel(T, bytes, channels).run(&input, &output);
                for (output, 0..) |value, i| {
                    const channel = i % channels;
                    const mapped = if (channel == 0) channels - 1 else if (channel == channels - 1) 0 else channel;
                    std.debug.assert(value == input[i - channel + mapped]);
                }
                std.mem.doNotOptimizeAway(&output);
            }
        }
    }
}
