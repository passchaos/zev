"""Keep command output and publish a readable failure annotation in public checks."""
import re
import subprocess
import sys


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    argv = sys.argv[1:]
    if argv and argv[0] == "--": argv = argv[1:]
    if not argv: raise SystemExit("report_ci.py requires a command")
    result = subprocess.run(argv, text=True, encoding="utf-8", errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    print(result.stdout, end="", flush=True)
    if not result.returncode:
        for line in result.stdout.splitlines():
            if re.match(r"^\w+ selected=\w+ calls=\d+ source=\w+", line) or re.search(r"\bid=[0-9a-f]{64}\b", line):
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
