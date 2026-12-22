"""Boot a pinned x86 Linux image and require real CPU hotplug results."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import urllib.request


URL = "https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/x86_64/alpine-virt-3.23.3-x86_64.iso"
ISO_SHA256 = "d91fb5c7a73528c89e0a1aa9a7d959f9deb9ca3dc5211e39bd73fd7df0d9070e"
KERNEL_SHA256 = "53a7ac3ed9d850039e0b0102149b346c631ea4d32d2c5dfabcbfd5e852ed7a28"
CONFIG_SHA256 = "ab93744611b1aa4dea6e2a3eadb1ff67d578e5a561d04a69c59471d97b08b94c"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def prepare_kernel(iso, directory, tar):
    directory.mkdir(parents=True, exist_ok=True)
    if iso is None:
        iso = directory / "alpine.iso"
        with urllib.request.urlopen(URL, timeout=120) as response, iso.open("wb") as target:
            shutil.copyfileobj(response, target, 1024 * 1024)
    if sha(iso.read_bytes()) != ISO_SHA256:
        raise RuntimeError("x86 hotplug Alpine ISO checksum mismatch")
    kernel = subprocess.check_output([tar, "-xOf", str(iso), "boot/vmlinuz-virt"], timeout=60)
    config = subprocess.check_output([tar, "-xOf", str(iso), "boot/config-6.18.7-0-virt"], timeout=60)
    if sha(kernel) != KERNEL_SHA256 or sha(config) != CONFIG_SHA256:
        raise RuntimeError("x86 hotplug kernel/config checksum mismatch")
    flags = set(config.decode().splitlines())
    for key in ["X86_64", "SMP", "HOTPLUG_CPU", "SYSFS", "PROC_FS", "BLK_DEV_INITRD", "RD_GZIP", "SERIAL_8250_CONSOLE"]:
        if f"CONFIG_{key}=y" not in flags:
            raise RuntimeError("missing guest kernel facility: " + key)
    image = directory / "vmlinuz"
    image.write_bytes(kernel)
    (directory / "config").write_bytes(config)
    return image, {"release": "6.18.7-0-virt", "iso_url": URL, "iso_sha256": ISO_SHA256,
                   "image_sha256": KERNEL_SHA256, "config_sha256": CONFIG_SHA256}


def hotplug_reports(selected):
    def stable(online):
        return f"thread_hotplug stable online={online} selected={selected} process_calls=1 thread_calls=1"

    def transition(point, online, scope, stage, reason):
        return (f"thread_hotplug transition point={point} online={online} scope={scope} stage={stage} "
                f"reason={reason} selected=base fallback_calls=1 force=rejected")

    return [stable("0-1"), transition("before_final_online", "0", "process", "online_after", "scope_changed"),
            stable("0"), transition("before_final_online", "0-1", "thread", "online_after", "scope_changed"),
            stable("0-1"), transition("before_cpuinfo", "0", "thread", "cpuinfo", "incomplete_data"),
            stable("0"), transition("before_cpuinfo", "0-1", "process", "cpuinfo", "incomplete_data"), stable("0-1")]


def validate(output, mode, selected):
    lines = [line for line in output.splitlines() if line.startswith("thread_hotplug ")]
    if mode == "mixed":
        expected = ["thread_hotplug mixed online=0-1 cpu0_sse42=yes cpu1_sse42=no selected=base "
                    "process_calls=2 thread_calls=2 force=rejected",
                    "thread_hotplug mixed online=0 cpu0_sse42=yes selected=x86_v2 "
                    "process_calls=1 thread_calls=1 force=accepted"]
        final = "thread_hotplug mixed status=passed online=0-1 selected=base process_calls=1 thread_calls=1 force=rejected"
    else:
        expected = hotplug_reports(selected)
        final = f"thread_hotplug status=passed stable=5 interrupted=4 selected={selected} online=0-1"
    if not lines or lines[:-1] != expected:
        raise RuntimeError("missing or incorrect x86 hotplug case reports")
    summary = re.fullmatch(re.escape(final) + r" id=([0-9a-f]{64}) thread_build=([0-9a-f]{64})", lines[-1])
    if summary is None or summary[1] == summary[2]:
        raise RuntimeError("missing or invalid x86 hotplug guest summary")
    return lines, summary.groups()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--initramfs", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--iso", type=Path)
    parser.add_argument("--tar", default="bsdtar")
    parser.add_argument("--runner", default="qemu-system-x86_64")
    args = parser.parse_args()
    if shutil.which(args.runner) is None:
        raise RuntimeError("missing full-system x86 runner: " + args.runner)
    initramfs = json.loads(args.initramfs.with_suffix(args.initramfs.suffix + ".json").read_text())
    if (initramfs["schema"] != "zev.x86-hotplug-initramfs/1" or
            initramfs["artifact_sha256"] != sha(args.artifact.read_bytes()) or
            initramfs["archive_sha256"] != sha(args.initramfs.read_bytes())):
        raise RuntimeError("x86 hotplug guest init or initramfs identity mismatch")
    image, kernel = prepare_kernel(args.iso, args.output.parent / "kernel", args.tar)
    version = subprocess.check_output([args.runner, "--version"], text=True, timeout=30)
    evidence = {"schema": "zev.x86-hotplug-execution/1", "status": "incomplete", "kernel": kernel,
                "initramfs": initramfs, "runner": version, "cases": []}

    def save():
        args.output.write_text(json.dumps(evidence, indent=2) + "\n")

    build_ids = None
    for cpu, mode, selected in [("max", "v2", "x86_v2"), ("max,-sse4.2", "base", "base"), ("max", "mixed", "base")]:
        topology = ["-smp", "2"]
        if mode == "mixed":
            topology = ["-smp", "cpus=1,maxcpus=2,sockets=2,cores=1,threads=1",
                        "-device", "max-x86_64-cpu,socket-id=1,core-id=0,thread-id=0,sse4.2=off"]
        command = [args.runner, "-machine", "q35", "-cpu", cpu, *topology, "-m", "256M",
                   "-accel", "tcg,thread=single", "-display", "none", "-serial", "stdio", "-monitor", "none",
                   "-nic", "none", "-no-reboot", "-kernel", str(image), "-initrd", str(args.initramfs),
                   "-append", "console=ttyS0 quiet panic=-1 rdinit=/init -- " + mode]
        record = {"cpu": cpu, "mode": mode, "command": command}
        evidence["cases"].append(record)
        try:
            result = subprocess.run(command, text=True, encoding="utf-8", errors="replace", stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, timeout=120)
        except subprocess.TimeoutExpired as err:
            record.update(timeout=True, output=(err.stdout or b"").decode("utf-8", errors="replace"))
            save()
            print(record["output"][-8000:], flush=True)
            raise
        record.update(exit_code=result.returncode, output=result.stdout)
        save()
        try:
            if result.returncode:
                raise RuntimeError(f"QEMU exited with status {result.returncode}")
            lines, ids = validate(result.stdout, mode, selected)
            if build_ids is not None and ids != build_ids:
                raise RuntimeError("CPU configurations used different Plan builds")
        except RuntimeError as err:
            print(result.stdout[-8000:], flush=True)
            raise RuntimeError(f"{mode} ({cpu}): {err}") from err
        build_ids = ids
        record["reports"] = lines
        print(lines[-1] + f" cpu={cpu} artifact={initramfs['artifact_sha256']}", flush=True)
    evidence["status"] = "passed"
    evidence["scope"] = "full guest kernel CPU online/offline; mixed mode verifies distinct per-vCPU CPUID"
    save()


if __name__ == "__main__":
    main()
