const builtin = @import("builtin");
const std = @import("std");
const text = @import("text");
const z = @import("zev");

pub const panic = std.debug.FullPanic(panicToStderr);

fn write(fd: c_int, bytes: []const u8) bool {
    var remaining = bytes;
    while (remaining.len != 0) {
        const n = std.c.write(fd, remaining.ptr, remaining.len);
        if (n <= 0) return false;
        remaining = remaining[@intCast(n)..];
    }
    return true;
}

fn panicToStderr(message: []const u8, _: ?usize) noreturn {
    _ = write(2, message);
    _ = write(2, "\n");
    std.c._exit(70);
}

fn hasBmi() bool {
    const max_leaf = asm volatile ("cpuid"
        : [_] "={eax}" (-> u32),
        : [_] "{eax}" (@as(u32, 0)),
        : .{ .ebx = true, .ecx = true, .edx = true });
    if (max_leaf < 7) return false;
    const flags = asm volatile ("cpuid"
        : [_] "={ebx}" (-> u32),
        : [_] "{eax}" (@as(u32, 7)),
          [_] "{ecx}" (@as(u32, 0)),
        : .{ .eax = true, .ecx = true, .edx = true });
    return flags & (1 << 3) != 0;
}

pub export fn main(argc: c_int, _: [*]const [*:0]const u8) c_int {
    if (argc == 2) @panic("direct C consumer panic check");
    const reason: @TypeOf(text.Manifest.reason) = if (builtin.os.tag == .freebsd) .unsupported_platform else .explicit_direct;
    if (text.Manifest.mode != .direct or text.Manifest.reason != reason) return 1;
    const plan = text.resolve(undefined, .{ .pick = .available }) catch return 2;
    if (plan.explain(.countStarts, 129).selected != .base) return 3;

    var bytes: [193]u8 = undefined;
    for (&bytes, 0..) |*byte, i| byte.* = @truncate(i * 37 + 13);
    std.mem.doNotOptimizeAway(&bytes);
    const calls = text.observed(.countStarts, .base);
    for (0..64) |offset| for (0..130) |len| {
        const input = bytes[offset..][0..len];
        var count: usize = 0;
        for (input) |byte| count += @intFromBool(byte < 128 or byte >= 192);
        if (text.direct.countStarts(input) != count or plan.countStarts(input) != count) return 4;
    };
    if (text.observed(.countStarts, .base) != calls + 2 * 64 * 130) return 5;

    const D = z.Block(u8, .{ .fixed = 1 });
    var output: [2]u8 = .{ 0, 0xa5 };
    for (&bytes, 0..) |byte, i| {
        D.store(&output, D.saturatingAdd(D.load(bytes[i..]), D.splat(17)));
        if (output[0] != byte +| 17 or output[1] != 0xa5) return 6;
    }
    if (!write(1, "zev direct status=passed target=" ++ @tagName(builtin.os.tag) ++
        " mode=direct reason=" ++ @tagName(reason) ++ " inputs=8320 calls=16640 single_lane=193 bmi=") or
        !write(1, if (hasBmi()) "yes" else "no") or !write(1, " build_id=") or
        !write(1, text.build_id) or !write(1, "\n")) return 7;
    return 0;
}
