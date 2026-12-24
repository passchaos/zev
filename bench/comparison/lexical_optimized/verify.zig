const std = @import("std");
const s = @import("shared.zig");

test "real foreign lexical adapters preserve geometry tails and all BF16 bits" {
    s.prepare();
    var words: [37 * 65 + 8]u16 = undefined;
    var tokens: [31]u32 = undefined;
    for (0..4) |pattern| {
        for (0..8) |offset| {
            for (0..66) |width| {
                for (words[offset..][0 .. 37 * width], 0..) |*word, i| word.* = switch (pattern) {
                    0 => 0x3d00 + @as(u16, @intCast(i * 73 % 1024)),
                    1 => ([_]u16{ 0x5d80, 0x3f80, 0xdd80 })[if (width == 0) 0 else i / width % 3],
                    2 => ([_]u16{ 0, 0x8000, 1, 0x8001, 0x3f80, 0x3f81, 0x3f82 })[i % 7],
                    else => ([_]u16{ 0x7f80, 0xff80, 0x7fc1, 0x3f80 })[i % 4],
                };
                for (&tokens, 0..) |*token, i| token.* = @intCast(if (pattern == 1) i % 3 else (i * 13 + 7) % 37);
                for ([_]usize{ 0, 1, 3, 7, 17, 31 }) |n| {
                    for (s.entries, s.names) |entry, name|
                        try s.check(entry, name, words[offset..][0 .. 37 * width], tokens[0..n], width, width);
                }
            }
        }
    }
    const small = [_]u16{ 0x3f80, 0x4000, 0x4040, 0x4080 };
    for (s.entries, s.names) |entry, name| {
        try s.check(entry, name, &small, &.{2}, 2, 2);
        try s.check(entry, name, small[0..3], &.{0}, 2, 2);
        try s.check(entry, name, &small, &.{0}, 2, 1);
        try s.check(entry, name, &.{}, &.{0}, 2, 2);
    }
    for (0..2048) |block| {
        for (words[0..32], 0..) |*word, lane| word.* = @intCast(block * 32 + lane);
        for (s.entries, s.names) |entry, name|
            try s.check(entry, name, words[0..32], &.{0}, 32, 32);
    }
}
