"""Keep the standalone stock-Zig proof identical to the design appendix."""
from pathlib import Path
import re


def main():
    repo = Path(__file__).resolve().parents[1]
    design = (repo / "docs/design.md").read_text(encoding="utf-8").split("## 附录：", 1)[1]
    for name in ["build.zig", "leaf.zig", "main.zig"]:
        expected = re.search(r"\*\*`" + re.escape(name) + r"`\*\*\s*```zig\n(.*?)```", design, re.S).group(1)
        if (repo / "tools/proof" / name).read_text(encoding="utf-8") != expected:
            raise SystemExit("appendix source drift: " + name)
    print("3 standalone proof files match docs/design.md exactly")


if __name__ == "__main__":
    main()
