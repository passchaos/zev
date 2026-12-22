//! Developer-only adapter to Vort's actual stored-gzip and VHDX APIs.
const std = @import("std");
const vort = @import("vort");
const deflate = vort.deflate;
const vhdx = vort.vhdx;

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    const mode = args.next() orelse return error.MissingMode;
    const input_path = args.next() orelse return error.MissingInput;
    const dir = std.Io.Dir.cwd();
    const bytes = try dir.readFileAlloc(init.io, input_path, init.gpa, .limited(32 * 1024 * 1024));
    defer init.gpa.free(bytes);
    if (std.mem.eql(u8, mode, "check-vhdx")) {
        if (args.next() != null) return error.UnexpectedArgument;
        _ = try vhdx.parse(bytes, .{});
        return;
    }
    const output_path = args.next() orelse return error.MissingOutput;
    if (args.next() != null) return error.UnexpectedArgument;
    const wire = if (std.mem.eql(u8, mode, "gzip")) blk: {
        const encoded = try deflate.encodeGzipStoredAlloc(init.gpa, bytes);
        errdefer init.gpa.free(encoded);
        const plain = try init.gpa.alloc(u8, bytes.len);
        defer init.gpa.free(plain);
        if (try deflate.decodeGzipStored(encoded, plain) != bytes.len or !std.mem.eql(u8, bytes, plain))
            return error.WrongGzipRoundTrip;
        break :blk encoded;
    } else if (std.mem.eql(u8, mode, "vhdx")) blk: {
        const encoded = try vhdx.encodeAlloc(init.gpa, bytes, .{ .block_size = 1 << 20 });
        errdefer init.gpa.free(encoded);
        _ = try vhdx.parse(encoded, .{});
        break :blk encoded;
    } else return error.UnknownMode;
    defer init.gpa.free(wire);
    try dir.writeFile(init.io, .{ .sub_path = output_path, .data = wire });
}
