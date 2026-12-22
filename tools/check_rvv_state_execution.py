"""Execute real RVV OS observations; never count them as RVV kernel execution."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, required=True)
    parser.add_argument("--runner", default="qemu-riscv64")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    identity = hashlib.sha256(args.artifact.read_bytes()).hexdigest()
    evidence = {"schema": "zev.rvv-state-execution/1", "status": "incomplete",
                "artifact_sha256": identity, "cases": [],
                "runner_version": subprocess.run([args.runner, "--version"], text=True,
                    capture_output=True, check=True, timeout=30).stdout}
    for cpu, vector in [("rv64,v=true,vlen=128,elen=64", True),
                        ("rv64,v=true,vlen=256,elen=64", True),
                        ("rv64,v=true,vlen=512,elen=64", True), ("rv64,v=false", False)]:
        command = [args.runner, "-cpu", cpu, str(args.artifact)]
        result = subprocess.run(command, text=True, encoding="utf-8", errors="replace",
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
        evidence["cases"].append({"cpu": cpu, "command": command,
                                  "exit_code": result.returncode, "output": result.stdout})
        args.output.write_text(json.dumps(evidence, indent=2) + "\n")
        report = re.search(r"rvv state hwcap=0x([0-9a-f]+) elf_vector=(yes|no) isa=(yes|no|unknown) "
                           r"source=(hwprobe|hwcap|unknown) permission=(yes|no|unknown) control=0x([0-9a-f]+) checked=true", result.stdout)
        if (result.returncode or report is None or (report[2] == "yes") != vector
                or bool(int(report[1], 16) & (1 << 21)) != vector):
            raise RuntimeError(cpu + ": " + result.stdout)
        print(report[0] + " cpu=" + cpu + " id=" + identity, flush=True)
    evidence.update(status="passed", scope="real HWCAP and thread control observations, including failure to grant permission; "
                    "RVV kernel execution, final ISA isolation and thread-bound Plan are not certified")
    args.output.write_text(json.dumps(evidence, indent=2) + "\n")


if __name__ == "__main__":
    main()
