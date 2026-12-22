"""Execute stock Linux and require actual RVV permission, VLEN and results."""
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
        raise RuntimeError("missing full-system RISC-V runner: " + args.runner + "; install qemu-system-riscv")
    kernel = args.kernel_directory / "Image"
    reference = json.loads((args.kernel_directory / "kernel.json").read_text())
    if reference["image_sha256"] != hashlib.sha256(kernel.read_bytes()).hexdigest():
        raise RuntimeError("Linux guest kernel identity mismatch")
    evidence = {"schema": "zev.rvv-guest-execution/1", "status": "incomplete", "kernel": reference,
                "initramfs_sha256": hashlib.sha256(args.initramfs.read_bytes()).hexdigest(), "cases": [],
                "runner_version": subprocess.run([args.runner, "--version"], text=True, capture_output=True,
                                                 check=True, timeout=30).stdout}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    for cpu, vl in [("rv64,v=true,vlen=128,elen=64", 16), ("rv64,v=true,vlen=256,elen=64", 32),
                    ("rv64,v=true,vlen=512,elen=64", 64), ("rv64,v=false", 0)]:
        command = [args.runner, "-machine", "virt", "-cpu", cpu, "-smp", "1", "-m", "256M",
                   "-accel", "tcg,thread=single", "-display", "none", "-serial", "stdio", "-monitor", "none",
                   "-nic", "none", "-no-reboot", "-kernel", str(kernel), "-initrd", str(args.initramfs),
                   "-append", "console=ttyS0 panic=-1 rdinit=/init"]
        case = {"cpu": cpu, "command": command, "expected_vl_bytes": vl}
        evidence["cases"].append(case)
        try:
            result = subprocess.run(command, text=True, encoding="utf-8", errors="replace", stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, timeout=120)
        except subprocess.TimeoutExpired:
            case["timeout"] = True
            args.output.write_text(json.dumps(evidence, indent=2) + "\n")
            raise
        case.update(exit_code=result.returncode, output=result.stdout)
        args.output.write_text(json.dumps(evidence, indent=2) + "\n")
        report = re.search(r"rvv guest status=passed isa=(yes|no) permission=(yes|no|unknown) selected=(rvv|base) "
                           r"vl_bytes=(\d+) inputs=16416 protected_tails=(\d+) calls=(\d+) transitions=(\d+) "
                           r"plan=thread build_id=([0-9a-f]{64})", result.stdout)
        fork_child = re.search(r"thread_plan fork child cached_std=stale old_host=rejected old_plan=rejected fresh=passed id=([0-9a-f]{64})", result.stdout)
        fork_parent = re.search(r"thread_plan fork mode=runtime stale_call=skipped parent=passed id=([0-9a-f]{64})", result.stdout)
        if (result.returncode or report is None or int(report[4]) != vl or report[3] != ("rvv" if vl else "base")
                or report[1] != ("yes" if vl else "no") or (vl and report[2] != "yes")
                or int(report[5]) != (vl or 16) * 2 + 1 or int(report[6]) != bool(vl) or int(report[7]) != bool(vl)
                or fork_child is None or fork_parent is None or fork_child[1] != report[8] or fork_parent[1] != report[8]
                or (vl and "rvv guest transition elf=no isa=yes before=no after=yes calls=1" not in result.stdout)):
            raise RuntimeError(cpu + ": " + result.stdout[-12000:])
        print(fork_child[0] + " cpu=" + cpu, flush=True)
        print(fork_parent[0] + " cpu=" + cpu, flush=True)
        print(report[0] + " cpu=" + cpu + " id=" + evidence["initramfs_sha256"], flush=True)
    evidence.update(status="passed", scope="generated thread Plan full Linux guest RVV results, protected tails, fork lifecycle and exec/off/on transitions; no hardware throughput or process-scope guarantee")
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")


if __name__ == "__main__":
    main()
