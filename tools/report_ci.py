"""Keep command output and publish a readable failure annotation in public checks."""
import re
import subprocess
import sys


def notice_messages(output):
    messages = []
    scalar = {}
    rvv = {}
    for line in output.splitlines():
        if (line.startswith(("rvv guest status=passed ", "thread_plan fork "))
                and re.search(r"\bcpu=rv64(?:,|\b)", line)):
            identity = re.search(r"\b(?:build_id|id)=([0-9a-f]{64})\b", line)
            if identity:
                rvv.setdefault(identity[1], []).append(line)
                continue
        report = re.search(r"\bscalar_abi type=(\w+) mode=(\w+) selected=(\w+) backend=(\w+) cases=(\d+) id=([0-9a-f]{64})\b", line)
        if report:
            kind, mode, profile, backend, cases, identity = report.groups()
            group = scalar.setdefault(identity, {"mode": mode, "types": {}})
            group["types"][kind] = (profile, backend, int(cases))
        elif re.match(r"^\w+ selected=\w+ calls=\d+ source=\w+", line) or re.search(r"\bid=[0-9a-f]{64}\b", line):
            messages.append(line)
    # GitHub limits annotations per step/job. Keep every scalar type's selected
    # entry while using one notice per artifact instead of twelve or twenty-four.
    for identity, group in scalar.items():
        types = group["types"]
        profiles = ",".join(kind + ":" + value[0] for kind, value in types.items())
        backends = ",".join(dict.fromkeys(value[1] for value in types.values()))
        cases = sum(value[2] for value in types.values())
        messages.append(f"scalar_abi mode={group['mode']} types={len(types)} cases={cases} profiles={profiles} backends={backends} id={identity}")
    # Four RVV configurations each produce child, parent and kernel reports.
    # One notice per generated Plan preserves all twelve within the step limit.
    messages.extend("\n".join(dict.fromkeys(lines)) for lines in rvv.values())
    return messages


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    argv = sys.argv[1:]
    if argv and argv[0] == "--": argv = argv[1:]
    if not argv: raise SystemExit("report_ci.py requires a command")
    result = subprocess.run(argv, text=True, encoding="utf-8", errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    print(result.stdout, end="", flush=True)
    if not result.returncode:
        for line in notice_messages(result.stdout):
            message = line.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            print("::notice title=Zev workload execution::" + message, flush=True)
    if result.returncode:
        lines = result.stdout.splitlines()
        selected = []
        for index, line in enumerate(lines):
            if re.search(r"error|failure|undeclared|unverified|missing|duplicate|externally-managed|expected|found", line, re.I):
                selected.extend(lines[max(0, index - 1):index + 3])
        message = "\n".join(dict.fromkeys(selected or lines[-20:]))[:3500]
        message = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
        print("::error title=Zev validation failure::" + message, flush=True)
    return result.returncode


if __name__ == "__main__":
    sys.exit(main())
