"""Validate every timing cell and compare against the fastest measured adapters."""
import json
from pathlib import Path
import statistics
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
from comparison.stats import paired

NAMES = ["old_ordinary", "old_fixed8", "next_ordinary", "next_fixed8", "highway_static", "highway_dynamic",
         "highway_native", "highway_vector_g1", "highway_vector_g2", "highway_vector_g4",
         "fearless_static", "fearless_dynamic", "fearless_vector8"]


def summarize(rows, case, rounds):
    if len(rows) != len(NAMES) * rounds:
        raise ValueError("incomplete timing matrix")
    values = {name: [] for name in NAMES}
    iterations = rows[0]["iterations"]
    for index, row in enumerate(rows):
        r, position = divmod(index, len(NAMES))
        mode = NAMES[(r + (position if r % 2 == 0 else len(NAMES) - 1 - position)) % len(NAMES)]
        if ((row["width"], row["tokens"], row["rows"], row["offset"]) != tuple(case)
                or row["round"] != r or row["mode"] != mode
                or row["iterations"] != iterations or not row["verified"]
                or iterations <= 0 or row["elapsed_ns"] <= 0):
            raise ValueError("invalid order, shape, timing or output validation")
        values[mode].append(row["elapsed_ns"] / iterations)
    hwy = [min(values[name][r] for name in NAMES if name.startswith("highway_")) for r in range(rounds)]
    fs = [min(values[name][r] for name in NAMES if name.startswith("fearless_")) for r in range(rounds)]
    return {"case": list(case), "rounds": rounds,
            "timings_ns": {name: statistics.median(v) for name, v in values.items()},
            "paired": {"old/next": paired(values["old_ordinary"], values["next_ordinary"]),
                       "old_fixed8/next": paired(values["old_fixed8"], values["next_ordinary"]),
                       "best_highway/next": paired(hwy, values["next_ordinary"]),
                       "best_fearless/next": paired(fs, values["next_ordinary"])},
            "scope": "paired within-process round intervals; not cross-process or end-to-end claims"}


def main():
    directory = Path(sys.argv[1])
    config = json.loads((directory / "config.json").read_text())
    results = []
    for item in config["samples"]:
        rows = [json.loads(line) for line in (directory / item["file"]).read_text().splitlines()]
        result = summarize(rows, item["case"], config["rounds"])
        result.update(cpu=item["cpu"], process=item["process"])
        if "split" in item:
            result["split"] = item["split"]
        results.append(result)
    print(json.dumps({"complete": True, "results": results}, indent=2))


if __name__ == "__main__":
    main()
