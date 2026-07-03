const std = @import("std");
const zev = @import("zev");
const package = @import("build.zig.zon");

test "public version matches package metadata" {
    try std.testing.expectEqualStrings(package.version, zev.version);
}
