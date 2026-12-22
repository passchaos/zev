//! Sparse checkpoint replay. Original token IDs keep their model row addresses.
const std = @import("std");

pub const Option = extern struct {
    tokens: [*]const u32,
    count: usize,
    expected: [*]const f32,
    output: [*]f32,
};

pub const Bank = struct {
    width: usize,
    vocab: usize,
    rows: usize,
    checkpoint: []u8,
    weights: []u16,
    options: []Option,
    allocations: std.heap.ArenaAllocator,

    pub fn deinit(self: *Bank) void {
        self.allocations.deinit();
        std.heap.page_allocator.free(self.checkpoint);
    }
};

fn take(input: *[]const u8, len: usize) ![]const u8 {
    if (input.len < len) return error.TruncatedLexicalBank;
    const bytes = input.*[0..len];
    input.* = input.*[len..];
    return bytes;
}

fn readU32(input: *[]const u8) !u32 {
    return std.mem.readInt(u32, (try take(input, 4))[0..4], .little);
}

pub fn parse(allocator: std.mem.Allocator, data: []const u8) !Bank {
    if (comptime @import("builtin").cpu.arch.endian() != .little) return error.UnsupportedLexicalBankEndian;
    var input = data;
    if (!std.mem.eql(u8, try take(&input, 16), "zev.lex-bank/1\x00\x00")) return error.BadLexicalBank;
    const width: usize = try readU32(&input);
    const vocab: usize = try readU32(&input);
    const rows: usize = try readU32(&input);
    const count: usize = try readU32(&input);
    const file_offset: usize = try readU32(&input);
    if (width != 4096 or vocab != 248320 or rows == 0 or rows > input.len / (4 + width * 2) or count == 0 or
        count > input.len / (4 + width * 2) or file_offset < 160 or file_offset > 16384 or file_offset % 8 != 0)
        return error.BadLexicalBank;

    // The virtual checkpoint is the original size. Only selected rows and the
    // metadata header are faulted in, so this preserves the row stride, gaps,
    // tensor alignment, and masked-page behavior without a full model copy.
    const checkpoint = try std.heap.page_allocator.alloc(u8, file_offset + width * vocab * 2);
    errdefer std.heap.page_allocator.free(checkpoint);
    const tensor = checkpoint[file_offset..];
    const aligned: []align(2) u8 = @alignCast(tensor);
    const weights = std.mem.bytesAsSlice(u16, aligned);
    std.mem.writeInt(u64, checkpoint[0..8], file_offset - 8, .little);
    const metadata = checkpoint[8..file_offset];
    @memset(metadata, ' ');
    _ = try std.fmt.bufPrint(metadata, "{{\"lm_head.weight\":{{\"dtype\":\"BF16\",\"shape\":[{d},{d}],\"data_offsets\":[0,{d}]}}}}", .{ vocab, width, tensor.len });

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const alloc = arena.allocator();
    const present = try alloc.alloc(bool, vocab);
    @memset(present, false);
    for (0..rows) |_| {
        const row: usize = try readU32(&input);
        if (row >= vocab or present[row]) return error.InvalidLexicalRow;
        present[row] = true;
        @memcpy(tensor[row * width * 2 ..][0 .. width * 2], try take(&input, width * 2));
    }
    const options = try alloc.alloc(Option, count);
    for (options) |*option| {
        const token_count: usize = try readU32(&input);
        if (token_count == 0 or token_count > input.len / 4) return error.InvalidLexicalSpan;
        const tokens = try alloc.alloc(u32, token_count);
        for (tokens) |*token| {
            token.* = try readU32(&input);
            if (token.* >= vocab or !present[token.*]) return error.InvalidLexicalSpan;
        }
        const bits = try take(&input, width * 2);
        const expected = try alloc.alloc(f32, width);
        for (expected, 0..) |*value, i| value.* = @bitCast(@as(u32, std.mem.readInt(u16, bits[i * 2 ..][0..2], .little)) << 16);
        const out = try alloc.alignedAlloc(f32, .@"64", width + 2);
        out[0] = 7;
        out[width + 1] = 7;
        option.* = .{ .tokens = tokens.ptr, .count = tokens.len, .expected = expected.ptr, .output = out[1..].ptr };
    }
    if (input.len != 0) return error.TrailingLexicalBank;
    return .{ .width = width, .vocab = vocab, .rows = rows, .checkpoint = checkpoint, .weights = weights, .options = options, .allocations = arena };
}
