#!/usr/bin/env python3
"""Read a screening summary CSV and print a workload-scoped Markdown report."""

import argparse
import csv
import math
from pathlib import Path
from collections import defaultdict

import summarize


def geomean(values):
    return math.exp(sum(math.log(value) for value in values) / len(values))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("summary", type=Path)
    args = parser.parse_args()
    with args.summary.open(newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != summarize.SUMMARY_FIELDS:
            parser.error("unexpected summary schema")
        rows = list(reader)
    expected = {(str(cpu), layout, *case) for cpu in (4, 24)
                for layout in summarize.LAYOUTS for case in summarize.CASES}
    seen = set()
    for row in rows:
        key = (row["cpu"], row["layout"], row["api"], int(row["n"]), row["pattern"], int(row["bit_offset"]))
        if key not in expected or key in seen:
            parser.error("unexpected or duplicate screening summary cell")
        seen.add(key)
        if row["processes"] != "1" or row["rounds_per_process"] != "12":
            parser.error("screening requires exactly one process per CPU/layout and 12 rounds")
        row["speed"] = float(row["paired_speedup_median"])
        row["aa"] = float(row["aa_ratio_median"])
        if any(not math.isfinite(row[field]) or row[field] <= 0 for field in ("speed", "aa")):
            parser.error("invalid ratio")
    if seen != expected:
        parser.error("incomplete screening summary matrix")

    print("# Bitmap zero-prefix SCREENING — not formal admission\n")
    print("Fixed CPU4/P and CPU24/E (parent-specified), two ELF layouts, one process per pair, "
          "12 balanced rounds. No retries or best-run selection. Both APIs share the same indirect "
          "scalar C ABI and oracle-verified return contract.\n")
    print("Each cell is the median of per-round `min(old,aa)/new`; >1 favors new. "
          "A/A is the separate median `old/aa` noise control, not another candidate. "
          "Geomeans below give each fixed matrix cell equal weight; they are descriptive, "
          "not production workload estimates. Layout/offset pooling here is display-only: "
          "the CSV retains each layout, CPU and offset separately. No Highway comparison.\n")
    print("## By CPU, kind and pattern\n")
    print("| CPU | kind | pattern | cells | ratio geomean | min | max | A/A min–max | worst n / offset / layout |")
    print("|---|---|---|---:|---:|---:|---:|---:|---|")
    groups = defaultdict(list)
    for row in rows:
        groups[row["cpu"], row["api"], row["pattern"]].append(row)
    for key, group in sorted(groups.items(), key=lambda item: (int(item[0][0]), *item[0][1:])):
        speeds = [row["speed"] for row in group]
        aa = [row["aa"] for row in group]
        worst = min(group, key=lambda row: row["speed"])
        print(f"| {' | '.join(key)} | {len(group)} | {geomean(speeds):.4f} | {min(speeds):.4f} | "
              f"{max(speeds):.4f} | {min(aa):.4f}–{max(aa):.4f} | "
              f"{worst['n']} / {worst['bit_offset']} / {worst['layout']} |")

    print("\n## Lowest paired ratios (all cells, not discarded)\n")
    print("New-time increase is `100*(1/ratio - 1)` versus the faster old/A/A slot. "
          "Negative values mean a speedup. A single screening process cannot distinguish "
          "repeatable regressions from all frequency/layout/order effects.\n")
    print("| CPU | kind | pattern | n | offset | layout | ratio | new time change | A/A |")
    print("|---|---|---|---:|---:|---|---:|---:|---:|")
    for row in sorted(rows, key=lambda row: row["speed"])[:20]:
        print(f"| {row['cpu']} | {row['api']} | {row['pattern']} | {row['n']} | {row['bit_offset']} | "
              f"{row['layout']} | {row['speed']:.4f} | {100 * (1 / row['speed'] - 1):+.2f}% | {row['aa']:.4f} |")

    print("\n## Every length, by CPU and kind\n")
    print("Entries are paired-ratio geomean [min, max] across both offsets and both layouts "
          "(four cells per entry). The min/max is retained to expose layout-dependent losses.\n")
    for cpu in ("4", "24"):
        for api in summarize.APIS:
            print(f"### CPU {cpu} — {api}\n")
            print("| n | " + " | ".join(summarize.PATTERNS) + " |")
            print("|---:" + "|---:" * len(summarize.PATTERNS) + "|")
            for n in summarize.LENGTHS:
                cells = []
                for pattern in summarize.PATTERNS:
                    values = [row["speed"] for row in groups[cpu, api, pattern] if int(row["n"]) == n]
                    cells.append(f"{geomean(values):.3f} [{min(values):.3f}, {max(values):.3f}]")
                print(f"| {n} | " + " | ".join(cells) + " |")
            print()

    print("## A/A cells furthest from 1\n")
    print("| CPU | kind | pattern | n | offset | layout | A/A | paired ratio |")
    print("|---|---|---|---:|---:|---|---:|---:|")
    for row in sorted(rows, key=lambda row: abs(math.log(row["aa"])), reverse=True)[:12]:
        print(f"| {row['cpu']} | {row['api']} | {row['pattern']} | {row['n']} | {row['bit_offset']} | "
              f"{row['layout']} | {row['aa']:.4f} | {row['speed']:.4f} |")


if __name__ == "__main__":
    main()
