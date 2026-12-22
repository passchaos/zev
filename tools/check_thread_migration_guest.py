"""Boot real Linux and require native-thread probe migration plus zero-entry rejection."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--runner", default="qemu-system-riscv64")
    parser.add_argument("--kernel-directory", type=Path, required=True)
    parser.add_argument("--initramfs", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if shutil.which(args.runner) is None:
        raise RuntimeError("missing complete RISC-V system emulator")
    kernel = args.kernel_directory / "Image"
    reference = json.loads((args.kernel_directory / "kernel.json").read_text())
    if hashlib.sha256(kernel.read_bytes()).hexdigest() != reference["image_sha256"]:
        raise RuntimeError("guest kernel identity mismatch")
    evidence = {"schema": "zev.thread-migration-guest/1", "status": "incomplete", "kernel": reference,
                "initramfs_sha256": hashlib.sha256(args.initramfs.read_bytes()).hexdigest(), "cases": []}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    for cpu in ["rv64,v=true,vlen=128,elen=64", "rv64,v=false"]:
        command = [args.runner, "-machine", "virt", "-cpu", cpu, "-smp", "1", "-m", "256M",
                   "-accel", "tcg,thread=single", "-display", "none", "-serial", "stdio", "-monitor", "none",
                   "-nic", "none", "-no-reboot", "-kernel", str(kernel), "-initrd", str(args.initramfs),
                   "-append", "console=ttyS0 panic=-1 rdinit=/init"]
        case = {"cpu": cpu, "command": command}
        evidence["cases"].append(case)
        try:
            result = subprocess.run(command, text=True, encoding="utf-8", errors="replace",
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
        except subprocess.TimeoutExpired:
            case["timeout"] = True
            args.output.write_text(json.dumps(evidence, indent=2) + "\n")
            raise
        case.update(exit_code=result.returncode, output=result.stdout)
        args.output.write_text(json.dumps(evidence, indent=2) + "\n")
        good = re.search(r"thread_migration mode=probe native_changed=yes hook=dirOpenFile selected=base "
                         r"source_plan=valid foreign_host=rejected foreign_plan=rejected calls=1 id=([0-9a-f]{64})", result.stdout)
        bad = re.search(r"thread_migration wrong_thread entries=0 id=([0-9a-f]{64})", result.stdout)
        complete = re.search(r"thread_migration guest status=passed bad_entries=0 id=([0-9a-f]{64})", result.stdout)
        if result.returncode or good is None or bad is None or complete is None or len({good[1], bad[1], complete[1]}) != 1:
            raise RuntimeError(cpu + ": " + result.stdout[-12000:])
        for report in [good[0], bad[0], complete[0]]:
            print(report + " cpu=" + cpu, flush=True)
    evidence.update(status="passed", scope="real Linux thread/TLS migration during probe, baseline-only fallback and wrong-thread zero-entry; no hardware throughput")
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")


if __name__ == "__main__":
    main()
