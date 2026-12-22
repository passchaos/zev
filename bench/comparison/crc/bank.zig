const std = @import("std");

pub const Kind = enum(u32) { ieee, castagnoli };
pub const Chunk = extern struct { ptr: [*]const u8, len: usize, expected: u32 };
pub const Group = extern struct { chunks: [*]const Chunk, count: usize, expected: u32 };

pub const Bank = struct {
    kind: Kind,
    groups: []Group,
    allocations: std.heap.ArenaAllocator,

    pub fn deinit(self: *Bank) void {
        self.allocations.deinit();
    }
};

fn take(bytes: *[]const u8, len: usize) ![]const u8 {
    if (len > bytes.len) return error.TruncatedCrcBank;
    const result = bytes.*[0..len];
    bytes.* = bytes.*[len..];
    return result;
}

fn next(bytes: *[]const u8) !u32 {
    return std.mem.readInt(u32, (try take(bytes, 4))[0..4], .little);
}

pub fn parse(allocator: std.mem.Allocator, data: []const u8) !Bank {
    var bytes = data;
    if (!std.mem.eql(u8, try take(&bytes, 16), "zev.crc-bank/1\x00\x00")) return error.InvalidCrcBank;
    const kind = std.enums.fromInt(Kind, try next(&bytes)) orelse return error.InvalidCrcBank;
    const count = try next(&bytes);
    if (count == 0 or count > bytes.len / 20) return error.InvalidCrcBank;
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const alloc = arena.allocator();
    const groups = try alloc.alloc(Group, count);
    for (groups) |*group| {
        const chunks_count = try next(&bytes);
        const expected = try next(&bytes);
        if (chunks_count == 0 or chunks_count > bytes.len / 12) return error.InvalidCrcBank;
        const chunks = try alloc.alloc(Chunk, chunks_count);
        for (chunks) |*chunk| {
            const len: usize = try next(&bytes);
            const offset: usize = try next(&bytes);
            const state = try next(&bytes);
            if (offset >= 64) return error.InvalidCrcBank;
            const memory = try alloc.alignedAlloc(u8, .@"64", len + offset + 1);
            const payload = memory[offset..][0..len];
            @memcpy(payload, try take(&bytes, len));
            chunk.* = .{ .ptr = payload.ptr, .len = len, .expected = state };
        }
        if (chunks[chunks.len - 1].expected != expected) return error.InvalidCrcBank;
        group.* = .{ .chunks = chunks.ptr, .count = chunks.len, .expected = expected };
    }
    if (bytes.len != 0) return error.TrailingCrcBankData;
    return .{ .kind = kind, .groups = groups, .allocations = arena };
}
