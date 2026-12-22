"""Fetch a source archive through stock Zig and run isolated package consumers."""
import argparse
from functools import partial
import hashlib
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import threading

from check_kernel_package import API, SOURCE, build_text
from release_source import ARCHIVE, checkout_commit, read_candidate


MAIN = r'''
const std = @import("std");
const z = @import("zev");
const text = @import("text");
const other = @import("other");
fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
pub fn main(init: std.process.Init) !void {
    const plan = try text.resolve(init.io, .{ .pick = .available });
    const second = try other.resolve(init.io, .{});
    var input: [193]u8 = undefined;
    for (&input, 0..) |*byte, i| byte.* = @truncate(i * 37);
    var inputs: usize = 0;
    for (0..64) |offset| for (0..130) |length| {
        const bytes = input[offset..][0..length];
        var expected: usize = 0;
        for (bytes) |byte| expected += @intFromBool(byte < 128 or byte >= 192);
        const selected = plan.explain(.countStarts, length).selected;
        const before = text.observed(.countStarts, selected);
        if (plan.countStarts(bytes) != expected) return error.IncorrectArchiveKernel;
        if (text.observed(.countStarts, selected) != before + 1) return error.WrongObservedEntry;
        if (text.direct.countStarts(bytes) != expected or second.countStarts(bytes) != expected) return error.IncorrectDirectOrSecondGroup;
        if (z.countIf(u8, bytes, starts) != expected) return error.IncorrectSharedModule;
        inputs += 1;
    };
    std.debug.print("archive_package mode={s} reason={s} selected={s} inputs={d} observed=1 id={s}\n", .{
        @tagName(text.Manifest.mode), @tagName(text.Manifest.reason),
        @tagName(plan.explain(.countStarts, 129).selected), inputs, text.build_id });
}
'''


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


def write_source(path, source):
    # The release receipts compare file bytes across Unix and Windows.
    path.write_bytes(source.encode("utf-8"))


def command(argv, cwd):
    result = subprocess.run(argv, cwd=cwd, text=True, encoding="utf-8", errors="replace",
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    if result.returncode:
        raise RuntimeError(f"command exited {result.returncode}: {argv}\n{result.stdout[-12000:]}")
    return result.stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--zig", required=True)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--archive", type=Path)
    source.add_argument("--candidate", type=Path)
    parser.add_argument("--expected-hash")
    args = parser.parse_args()
    repo = args.repo.resolve()
    commit = None if args.archive else checkout_commit(repo)
    candidate = read_candidate(args.candidate, commit) if args.candidate else None
    if args.candidate:
        args.archive = args.candidate / ARCHIVE
    version = command([args.zig, "version"], repo).strip()
    with tempfile.TemporaryDirectory(prefix="zev-archive-consumer-") as temporary:
        directory = Path(temporary)
        archive = directory / "zev.tar.gz"
        if args.archive:
            shutil.copyfile(args.archive, archive)
        else:
            command(["git", "archive", "--format=tar.gz", "--prefix=zev/", "--output=" + str(archive), commit], repo)
        archive_sha256 = hashlib.sha256(archive.read_bytes()).hexdigest()
        if candidate and archive_sha256 != candidate["archive_sha256"]:
            raise RuntimeError("copied archive differs from the release source candidate")
        cache = directory / "compiler-cache"
        consumer = directory / "consumer"
        consumer.mkdir()
        # Zig 0.16 fetch resolves through a project build root even before a
        # dependency is saved. Initialize that root without checkout imports.
        write_source(consumer / "build.zig", 'const std = @import("std"); pub fn build(_: *std.Build) void {}\n')
        write_source(consumer / "build.zig.zon", '.{ .name = .kernel_consumer, .version = "0.0.0", '
            '.fingerprint = 0x0a66cf0a904649a3, .minimum_zig_version = "0.16.0", '
            '.dependencies = .{}, .paths = .{ "" } }\n')
        server = ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=str(directory)))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            url = f"http://127.0.0.1:{server.server_port}/{archive.name}"
            package_hash = command([args.zig, "fetch", "--global-cache-dir", str(cache), url], consumer).strip()
            if not re.fullmatch(r"[A-Za-z0-9_.-]+", package_hash):
                raise RuntimeError("Zig fetch did not return a package hash: " + package_hash)
            if args.expected_hash and package_hash != args.expected_hash:
                raise RuntimeError("archive package hash differs from the expected source identity")
            fetched = consumer / "zig-pkg" / package_hash
            if not (fetched / "src/root.zig").is_file() or not fetched.resolve().is_relative_to(consumer.resolve()):
                matches = [str(p.relative_to(directory)) for p in directory.rglob("root.zig")]
                raise RuntimeError("package did not resolve inside the isolated fetched cache: hash=" + package_hash + " roots=" + repr(matches))
            # The dependency is a URL plus the actual Zig package hash. No
            # checkout path is present in the consumer's package manifest.
            zon = ('.{ .name = .kernel_consumer, .version = "0.0.0", '
                   '.fingerprint = 0x0a66cf0a904649a3, .minimum_zig_version = "0.16.0", '
                   '.dependencies = .{ .zev = .{ .url = ' + json.dumps(url) + ', .hash = ' + json.dumps(package_hash) + ' } }, '
                   '.paths = .{ "" } }\n')
            write_source(consumer / "build.zig.zon", zon)
            write_source(consumer / "kernels.zig", SOURCE)
            write_source(consumer / "main.zig", MAIN)
            (consumer / "helper").mkdir()
            write_source(consumer / "helper/root.zig", "pub const zero: usize = 0;\n")
            source_digest = hashlib.sha256((consumer / "kernels.zig").read_bytes()).hexdigest()
            cases = [
                ("native", build_text(), ["-Dcpu=native"]),
                ("baseline", build_text(), ["-Dcpu=baseline"]),
                ("withdrawn", build_text(api='.{ .countStarts = .{ .signature = fn ([]const u8) usize, .cases = .{} } }'), ["-Dcpu=baseline"]),
            ]
            results = []
            for name, build, options in cases:
                write_source(consumer / "build.zig", build)
                argv = [args.zig, "build", "--global-cache-dir", str(cache), "-Doptimize=ReleaseSafe", "-j1", "--summary", "all", *options]
                output = command(argv, consumer)
                if str(repo) in output:
                    raise RuntimeError("archive consumer compilation referred to the workspace checkout")
                hit = re.search(r"archive_package mode=(\w+) reason=(\w+) selected=(\w+) inputs=8320 observed=1 id=([0-9a-f]{64})", output)
                if not hit:
                    raise RuntimeError("consumer did not report its actual kernel verification: " + output)
                mode, reason, selected, identity = hit.groups()
                if name in {"native", "withdrawn"} and (mode != "direct" or selected != "base"):
                    raise RuntimeError(name + " did not use the expected direct baseline path")
                if source_digest != hashlib.sha256((consumer / "kernels.zig").read_bytes()).hexdigest():
                    raise RuntimeError("withdrawing an optimization changed the business source")
                record = {"case": name, "mode": mode, "reason": reason, "selected": selected,
                          "inputs": 8320, "observed": 1, "build_id": identity, "command": argv, "output": output}
                results.append(record)
                print(hit[0] + " case=" + name, flush=True)
            if len({r["build_id"] for r in results}) != 3:
                raise RuntimeError("distinct deployment configurations shared a build identity")
            # Refetching the same archive through Zig must preserve its identity.
            if command([args.zig, "fetch", "--global-cache-dir", str(cache), url], consumer).strip() != package_hash:
                raise RuntimeError("repeated archive fetch changed its package identity")
            report = {"schema": "zev.archive-package/1", "status": "passed", "commit": commit,
                      "zig": version, "archive_sha256": archive_sha256,
                      "archive_origin": "release_candidate" if candidate else "provided_file" if args.archive else "git_archive",
                      "expected_package_hash": args.expected_hash,
                      "archive_bytes": archive.stat().st_size, "package_hash": package_hash,
                      "dependency_kind": "url_and_zig_hash", "fetched_cache_isolated": True,
                      "package_cache_layout": "consumer/zig-pkg/<hash>",
                      "business_source_sha256": source_digest, "results": results,
                      "scope": "native target execution from a fetched Git source archive; no publication or throughput claim"}
            if args.output:
                args.output.parent.mkdir(parents=True, exist_ok=True)
                args.output.write_text(json.dumps(report, indent=2) + "\n")
            print(f"archive package passed: inputs=24960 package={package_hash} commit={commit or 'provided_archive'}", flush=True)
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    main()
