const std = @import("std");

const Mode = enum {
    require,
    diagnose,
};

const VerifyError = error{
    InvalidArguments,
    InvalidMode,
    InvalidTagName,
    GitCommandFailed,
    MissingReleaseTag,
    ReleaseTagDoesNotPointToHead,
    SignedReleaseTagVerificationFailed,
};

pub fn main(init: std.process.Init) !void {
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;
    defer stdout.flush() catch {};

    var stderr_buffer: [4096]u8 = undefined;
    var stderr_file_writer: std.Io.File.Writer = .init(.stderr(), init.io, &stderr_buffer);
    const stderr = &stderr_file_writer.interface;
    defer stderr.flush() catch {};

    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.skip();

    var mode: Mode = .require;
    var tag_arg: ?[]const u8 = null;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try printUsage(stdout);
            return;
        } else if (std.mem.eql(u8, arg, "--diagnose") or std.mem.eql(u8, arg, "--diagnostic")) {
            mode = .diagnose;
        } else if (std.mem.eql(u8, arg, "--require")) {
            mode = .require;
        } else if (std.mem.startsWith(u8, arg, "--mode=")) {
            mode = parseMode(arg["--mode=".len..]) catch {
                try stderr.print("invalid signed-tag mode: {s}\n", .{arg["--mode=".len..]});
                try printUsage(stderr);
                return VerifyError.InvalidMode;
            };
        } else if (tag_arg == null) {
            tag_arg = arg;
        } else {
            try stderr.print("unexpected argument: {s}\n", .{arg});
            try printUsage(stderr);
            return VerifyError.InvalidArguments;
        }
    }

    var detected_tag: ?[]u8 = null;
    defer if (detected_tag) |tag| init.gpa.free(tag);

    const tag: []const u8 = if (tag_arg) |arg| arg else tag: {
        const owned_tag = detectCurrentTag(init.gpa, init.io) catch |err| {
            try stderr.print("could not determine a git tag on HEAD; pass -Drelease-tag=v<version> or run from a tagged checkout\n", .{});
            if (mode == .diagnose) {
                try stdout.print("signed release tag diagnostic only: no tag was enforced ({s})\n", .{@errorName(err)});
                return;
            }
            return err;
        };
        detected_tag = owned_tag;
        break :tag owned_tag;
    };

    try verifyTagName(tag);
    try verifySignedTag(init.gpa, init.io, stdout, stderr, tag, mode);
}

fn parseMode(value: []const u8) VerifyError!Mode {
    if (std.mem.eql(u8, value, "require")) return .require;
    if (std.mem.eql(u8, value, "diagnose") or std.mem.eql(u8, value, "diagnostic")) return .diagnose;
    return VerifyError.InvalidMode;
}

fn printUsage(writer: *std.Io.Writer) !void {
    try writer.print(
        \\usage: zev-check-signed-tag [tag] [--mode=require|diagnose]
        \\
        \\Verifies that a release tag points to HEAD and that `git tag -v <tag>` succeeds.
        \\When no tag is provided, the tool checks the tag exactly pointing at HEAD.
        \\Use --mode=diagnose for local dry-runs before a signed tag exists.
        \\
    , .{});
}

fn verifyTagName(tag: []const u8) VerifyError!void {
    if (tag.len == 0 or tag[0] == '-') return VerifyError.InvalidTagName;
    for (tag) |byte| {
        if (byte < 0x20 or byte == 0x7f) return VerifyError.InvalidTagName;
    }
}

fn detectCurrentTag(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    var result = try runGit(allocator, io, &.{ "git", "describe", "--tags", "--exact-match", "HEAD" });
    defer freeRunResult(allocator, &result);

    if (!exitedZero(result.term)) return VerifyError.MissingReleaseTag;

    const trimmed = std.mem.trim(u8, result.stdout, " \t\r\n");
    if (trimmed.len == 0) return VerifyError.MissingReleaseTag;
    return allocator.dupe(u8, trimmed);
}

fn verifySignedTag(
    allocator: std.mem.Allocator,
    io: std.Io,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    tag: []const u8,
    mode: Mode,
) !void {
    const ref = try std.fmt.allocPrint(allocator, "refs/tags/{s}", .{tag});
    defer allocator.free(ref);

    var exists = try runGit(allocator, io, &.{ "git", "show-ref", "--verify", "--quiet", ref });
    defer freeRunResult(allocator, &exists);
    if (!exitedZero(exists.term)) {
        try stderr.print("release tag is not present in this checkout: {s}\n", .{ref});
        if (mode == .diagnose) {
            try stdout.print("signed release tag diagnostic only: missing tag {s} was not enforced\n", .{tag});
            return;
        }
        return VerifyError.MissingReleaseTag;
    }

    const commit_ref = try std.fmt.allocPrint(allocator, "{s}^{{commit}}", .{ref});
    defer allocator.free(commit_ref);
    var target = try runGit(allocator, io, &.{ "git", "rev-parse", "--verify", commit_ref });
    defer freeRunResult(allocator, &target);
    var head = try runGit(allocator, io, &.{ "git", "rev-parse", "--verify", "HEAD" });
    defer freeRunResult(allocator, &head);
    if (!exitedZero(head.term)) return VerifyError.GitCommandFailed;
    if (!exitedZero(target.term) or !std.mem.eql(u8, target.stdout, head.stdout)) {
        try stderr.print("release tag {s} does not point to the checked out commit\n", .{tag});
        if (mode == .diagnose) {
            try stdout.print("signed release tag diagnostic only: mismatched tag {s} was not enforced\n", .{tag});
            return;
        }
        return VerifyError.ReleaseTagDoesNotPointToHead;
    }

    var verified = try runGit(allocator, io, &.{ "git", "tag", "-v", "--", tag });
    defer freeRunResult(allocator, &verified);
    if (!exitedZero(verified.term)) {
        try stderr.print("git tag signature verification failed for {s}\n", .{tag});
        try printCaptured(stderr, verified.stdout, verified.stderr);
        if (mode == .diagnose) {
            try stdout.print("signed release tag diagnostic only: failed signature verification for {s} was not enforced\n", .{tag});
            return;
        }
        return VerifyError.SignedReleaseTagVerificationFailed;
    }

    try stdout.print("signed release tag OK: {s}\n", .{tag});
    const signature_status = std.mem.trim(u8, verified.stderr, " \t\r\n");
    if (signature_status.len != 0) try stdout.print("{s}\n", .{signature_status});
}

fn runGit(allocator: std.mem.Allocator, io: std.Io, argv: []const []const u8) !std.process.RunResult {
    return std.process.run(allocator, io, .{
        .argv = argv,
        .stdout_limit = .limited(64 * 1024),
        .stderr_limit = .limited(64 * 1024),
    }) catch |err| switch (err) {
        error.FileNotFound => return VerifyError.GitCommandFailed,
        else => |e| return e,
    };
}

fn freeRunResult(allocator: std.mem.Allocator, result: *std.process.RunResult) void {
    allocator.free(result.stdout);
    allocator.free(result.stderr);
}

fn exitedZero(term: std.process.Child.Term) bool {
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}

fn printCaptured(writer: *std.Io.Writer, stdout: []const u8, stderr: []const u8) !void {
    const trimmed_stdout = std.mem.trim(u8, stdout, " \t\r\n");
    const trimmed_stderr = std.mem.trim(u8, stderr, " \t\r\n");
    if (trimmed_stdout.len != 0) try writer.print("stdout:\n{s}\n", .{trimmed_stdout});
    if (trimmed_stderr.len != 0) try writer.print("stderr:\n{s}\n", .{trimmed_stderr});
}

test "signed tag mode parsing" {
    try std.testing.expectEqual(Mode.require, try parseMode("require"));
    try std.testing.expectEqual(Mode.diagnose, try parseMode("diagnose"));
    try std.testing.expectEqual(Mode.diagnose, try parseMode("diagnostic"));
    try std.testing.expectError(VerifyError.InvalidMode, parseMode("permissive"));
}

test "tag names reject option-like or control bytes" {
    try verifyTagName("v0.1.0");
    try std.testing.expectError(VerifyError.InvalidTagName, verifyTagName(""));
    try std.testing.expectError(VerifyError.InvalidTagName, verifyTagName("--bad"));
    try std.testing.expectError(VerifyError.InvalidTagName, verifyTagName("v0.1.0\n"));
}
