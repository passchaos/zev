const std = @import("std");
const Sha = std.crypto.hash.sha2.Sha256;

const Input = struct { path: []const u8 };
const Object = struct { profile: []const u8, sha256: [32]u8 };

fn fileHash(io: std.Io, path: []const u8) ![32]u8 {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var reader_buffer: [64 * 1024]u8 = undefined;
    var reader = file.reader(io, &reader_buffer);
    var bytes: [64 * 1024]u8 = undefined;
    var hash = Sha.init(.{});
    while (true) {
        const count = try reader.interface.readSliceShort(&bytes);
        hash.update(bytes[0..count]);
        if (count != bytes.len) break;
    }
    var result: [32]u8 = undefined;
    hash.final(&result);
    return result;
}

fn combine(hash: *Sha, label: []const u8, digest: [32]u8) void {
    var len: [8]u8 = undefined;
    std.mem.writeInt(u64, &len, label.len, .little);
    hash.update(&len);
    hash.update(label);
    hash.update(&digest);
}

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();
    var hash = Sha.init(.{});
    hash.update("zev.build/1");
    var source_hash = Sha.init(.{});
    var objects: std.ArrayList(Object) = .empty;
    defer {
        for (objects.items) |object| init.gpa.free(object.profile);
        objects.deinit(init.gpa);
    }
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--source-map")) {
            const path = args.next() orelse return error.MissingArgument;
            const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, path, init.gpa, .limited(16 * 1024 * 1024));
            defer init.gpa.free(bytes);
            const parsed = try std.json.parseFromSlice([]Input, init.gpa, bytes, .{});
            defer parsed.deinit();
            for (parsed.value) |input| {
                const digest = try fileHash(init.io, input.path);
                combine(&source_hash, input.path, digest);
            }
        } else if (std.mem.eql(u8, arg, "--source")) {
            const digest = try fileHash(init.io, args.next() orelse return error.MissingArgument);
            combine(&source_hash, "primary", digest);
        } else if (std.mem.eql(u8, arg, "--seed")) {
            combine(&hash, "configuration", try fileHash(init.io, args.next() orelse return error.MissingArgument));
        } else if (std.mem.eql(u8, arg, "--object")) {
            const profile = args.next() orelse return error.MissingArgument;
            const owned_profile = try init.gpa.dupe(u8, profile);
            errdefer init.gpa.free(owned_profile);
            const digest = try fileHash(init.io, args.next() orelse return error.MissingArgument);
            combine(&hash, profile, digest);
            try objects.append(init.gpa, .{ .profile = owned_profile, .sha256 = digest });
        } else return error.InvalidArgument;
    }
    if (objects.items.len == 0) return error.MissingBaselineObject;
    var sources: [32]u8 = undefined;
    source_hash.final(&sources);
    combine(&hash, "sources", sources);
    var id: [32]u8 = undefined;
    hash.final(&id);
    var buffer: [4096]u8 = undefined;
    var output: std.Io.File.Writer = .init(.stdout(), init.io, &buffer);
    const writer = &output.interface;
    try writer.print("pub const build_id = \"{x}\";\npub const source_id = \"{x}\";\n", .{ id, sources });
    try writer.print("pub const identity_bytes: [64]u8 = \"{x}\".*;\n", .{id});
    try writer.writeAll("pub const ObjectID = struct { profile: []const u8, sha256: []const u8 };\npub const object_ids = [_]ObjectID{\n");
    for (objects.items) |object| try writer.print(".{{ .profile = \"{s}\", .sha256 = \"{x}\" }},\n", .{ object.profile, object.sha256 });
    try writer.writeAll("};\n");
    try writer.flush();
}
