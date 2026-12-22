"""Execute the exact audited Zev direct consumers on an offline FreeBSD guest."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from release_report_checks import read_json, require, sha256


ISO_SHA256 = "5a262316dd17badd83dba6355a259341479a5133cb29d54b2585cf20d46292c7"
ISO_URL = "https://download.freebsd.org/releases/amd64/amd64/ISO-IMAGES/14.4/FreeBSD-14.4-RELEASE-amd64-bootonly.iso.xz"
MODES = ("ReleaseSafe", "Debug")
LOADER = """
boot_serial="YES"
console="comconsole"
comconsole_speed="115200"
autoboot_delay="1"
beastie_disable="YES"
"""
STARTUP = """#!/bin/sh
echo "zev freebsd guest os=$(uname -s) release=$(uname -r) arch=$(uname -m)"
for mode in ReleaseSafe Debug; do
    program="/zev/$mode"
    echo "zev freebsd artifact mode=$mode sha256=$(sha256 -q "$program")"
    ldd "$program"
    "$program"
    status=$?
    "$program" panic-check
    panic_status=$?
    echo "zev freebsd outcome mode=$mode run=$status panic=$panic_status"
done
/sbin/halt -p
"""


def read_audit(path, mode, cache):
    identity = sha256(path)
    reports = []
    for candidate in cache.glob("o/*/instruction_audit.json"):
        report = read_json(candidate)
        if report.get("artifact_sha256") == identity and report["status"] == "passed":
            reports.append(report)
    require(reports and all(report == reports[0] for report in reports),
            f"{mode}: missing or inconsistent audit for {identity}")
    report = reports[0]
    config = report["configuration"]
    require((config["arch"], config["os"], config["optimize"]) == ("x86_64", "freebsd", mode) and
            "bmi" not in config["baseline_features"] and len(config["groups"]) == 1 and
            not config["groups"][0]["components"] and set(row["profile"] for row in report["linked"]) == {"base"},
            f"{mode}: audit lacks strict FreeBSD direct configuration")
    return report


def boot(args, temp):
    payload = temp / "payload"
    payload.mkdir()
    artifacts = dict(zip(MODES, (args.release_safe, args.debug)))
    audits = {}
    for mode, path in artifacts.items():
        audits[mode] = read_audit(path, mode, args.cache_dir)
        shutil.copyfile(path, payload / mode)
        (payload / mode).chmod(0o755)
    loader = temp / "loader.conf"
    loader.write_bytes(subprocess.check_output([args.tar, "-xOf", str(args.iso), "boot/loader.conf"], timeout=30) +
                       LOADER.encode())
    startup = temp / "rc.local"
    startup.write_text(STARTUP)
    image = temp / "zev-freebsd.iso"
    remaster = [args.xorriso, "-indev", str(args.iso), "-outdev", str(image), "-boot_image", "any", "replay",
                "-map", str(loader), "/boot/loader.conf", "-map", str(startup), "/etc/rc.local",
                "-map", str(payload), "/zev", "-commit", "-end"]
    subprocess.run(remaster, timeout=150, check=True)
    command = [args.qemu, "-machine", "pc", "-cpu", "qemu64,-bmi1,-bmi2", "-smp", "1", "-m", "768M",
               "-accel", "tcg,thread=single", "-display", "none", "-serial", "stdio", "-monitor", "none",
               "-nic", "none", "-no-reboot", "-cdrom", str(image)]
    result = subprocess.run(command, text=True, encoding="utf-8", errors="replace",
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=150)
    evidence = {
        "schema": "zev.freebsd-direct/1", "status": "incomplete",
        "iso_url": ISO_URL, "original_iso_sha256": ISO_SHA256, "guest_iso_sha256": sha256(image),
        "runner_version": subprocess.check_output([args.qemu, "--version"], text=True).splitlines()[0],
        "remaster": remaster, "command": command, "exit_code": result.returncode, "console": result.stdout,
        "audits": audits,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")
    require(result.returncode == 0 and "zev freebsd guest os=FreeBSD release=14.4-RELEASE arch=amd64" in result.stdout,
            "FreeBSD guest did not boot and power off")
    pattern = (r"zev freebsd artifact mode=(\w+) sha256=([0-9a-f]{64})\n"
               r"(.*?)zev freebsd outcome mode=\1 run=(\d+) panic=(\d+)")
    matches = re.findall(pattern, result.stdout, re.DOTALL)
    require([row[0] for row in matches] == list(MODES), "missing FreeBSD execution records")
    for mode, identity, output, status, panic_status in matches:
        audit = audits[mode]
        expected = ("zev direct status=passed target=freebsd mode=direct reason=unsupported_platform"
                    " inputs=8320 calls=16640 single_lane=193 bmi=no build_id=" + audit["build_id"])
        require(identity == audit["artifact_sha256"] and status == "0" and panic_status == "70" and
                expected in output.splitlines() and "direct C consumer panic check" in output.splitlines() and
                re.search(r"libc\.so\.7\s+=>\s+/lib/libc\.so\.7\s+", output),
                f"{mode}: mismatched audited ELF, runtime, results, or panic exit")
        print(mode, expected, "sha256=" + identity, flush=True)
    evidence["status"] = "passed"
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--iso", type=Path, required=True)
    parser.add_argument("--release-safe", type=Path, required=True)
    parser.add_argument("--debug", type=Path, required=True)
    parser.add_argument("--cache-dir", type=Path, default=Path(".zig-cache"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--qemu", default="qemu-system-x86_64")
    parser.add_argument("--xorriso", default="xorriso")
    parser.add_argument("--tar", default="bsdtar")
    args = parser.parse_args()
    require(sha256(args.iso) == ISO_SHA256, "unexpected FreeBSD 14.4 boot-only ISO checksum")
    with tempfile.TemporaryDirectory(prefix="zev-freebsd-") as temporary:
        boot(args, Path(temporary))


if __name__ == "__main__":
    main()
