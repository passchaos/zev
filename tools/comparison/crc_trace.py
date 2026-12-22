"""Recompute the selection and holdout decision for the frozen Vort CRC replay."""
import gzip
import json
import struct
import zlib

from freeze_vort_crc import MAGIC, VORT, crc32c, sha
from .stats import paired, summarize


POLYNOMIALS = ("ieee", "castagnoli")
THRESHOLDS = (None, 0, 128, 8192, 65528)
REFERENCES = ("baseline_inline", "baseline_object", "specialized_object", "native_inline",
              "highway_static", "highway_dynamic", "highway_native", "vort")
CRITICAL = (0, 1, 4, 7, 127, 128, 129, 4096, 8191, 8192, 8193, 65527, 65528, 65529, 65535, 1048576)
ROUNDS = 24
RUNS = 5
CRITICAL_RUNS = 3


def corpus(root):
    banks = {}
    paths = {"training": set(), "validation": set()}
    for split in paths:
        for kind, polynomial in enumerate(POLYNOMIALS):
            name = f"{split}-{polynomial}"
            manifest = json.loads((root / f"{name}.json").read_text())
            compressed = (root / f"{name}.bin.gz").read_bytes()
            raw = gzip.decompress(compressed)
            if (manifest["source_commit"], manifest["split"], manifest["polynomial"], manifest["sha256"],
                    manifest["compressed_sha256"]) != (VORT, split, polynomial, sha(raw), sha(compressed)):
                raise ValueError("wrong frozen CRC bank: " + name)
            if raw[:16] != MAGIC or struct.unpack_from("<II", raw, 16) != (kind, len(manifest["groups"])):
                raise ValueError("invalid CRC bank header")
            position, calls, length, expected = 24, 0, 0, 0
            for group in manifest["groups"]:
                paths[split].add(group["source"]["path"])
                count, digest = struct.unpack_from("<II", raw, position)
                position += 8
                if count != len(group["lengths"]) or count != len(group["offsets_mod64"]) or digest != group["digest"] or not count:
                    raise ValueError("invalid CRC group")
                state = 0
                for size, offset in zip(group["lengths"], group["offsets_mod64"]):
                    if (size, offset) != struct.unpack_from("<II", raw, position) or not 0 <= offset < 64:
                        raise ValueError("invalid CRC chunk boundary")
                    recorded, = struct.unpack_from("<I", raw, position + 8)
                    position += 12
                    chunk = raw[position:position + size]
                    state = (crc32c if kind else zlib.crc32)(chunk, state)
                    if len(chunk) != size or state != recorded:
                        raise ValueError("incremental CRC oracle differs")
                    position += size
                    length += size
                if state != digest:
                    raise ValueError("CRC digest differs")
                expected += digest
                calls += count
            if position != len(raw):
                raise ValueError("trailing frozen CRC bytes")
            banks[split, polynomial] = (raw, {"dataset_sha256": sha(raw), "groups": len(manifest["groups"]),
                                              "length": length, "calls_per_iteration": calls, "expected": expected})
    if paths["training"] & paths["validation"]:
        raise ValueError("training and validation sources overlap")
    return banks


def sample_stats(text, polynomial, threshold, manifest=None, length=None):
    result = summarize([json.loads(line) for line in text.splitlines()])
    meta = result["metadata"]
    if (meta["kernel"] != polynomial or meta["prefer_from"] != threshold or not meta["incremental_validation"] or
            meta["rounds"] != ROUNDS or not set((*REFERENCES, "plan_baseline", "plan_planned")) <= set(meta["modes"])):
        raise ValueError("invalid CRC comparison metadata")
    if manifest:
        if any(meta[key] != value for key, value in manifest.items()) or not meta["verified_inputs"] or sum(meta["planned_routes"].values()) != manifest["calls_per_iteration"]:
            raise ValueError("sample and CRC corpus differ")
        if threshold is None and meta["planned_routes"]["base"] != manifest["calls_per_iteration"]:
            raise ValueError("enabled optimization in conservative CRC Plan")
    elif meta["length"] != length:
        raise ValueError("incorrect critical CRC length")
    return result


def choose(training):
    eligible = [row for row in training if row["threshold"] is not None and
                row["result"]["paired"]["plan_baseline/plan_planned"]["ci95"][0] > 1]
    chosen = max(eligible, key=lambda row: row["result"]["paired"]["plan_baseline/plan_planned"]["median_speedup"]) if eligible else training[0]
    reference = min(REFERENCES, key=lambda name: chosen["result"]["timings"][name]["median_ns"])
    return chosen["threshold"], reference


def decide(training, validation, critical):
    threshold, reference = choose(training)
    timings = [row["result"]["timings"] for row in validation]
    planned = [row["plan_planned"]["median_ns"] for row in timings]
    against_base = paired([row["plan_baseline"]["median_ns"] for row in timings], planned)
    against_best = paired([row[reference]["median_ns"] for row in timings], planned)
    regressions = [length for length in CRITICAL if sum(row["length"] == length and
                   row["result"]["paired"]["plan_baseline/plan_planned"]["ci95"][1] < 1 / 1.03 for row in critical) >= 2]
    return {"threshold": threshold, "reference": reference, "against_baseline": against_base, "against_best": against_best,
            "critical_regressions": regressions, "eligible": threshold is not None and against_best["ci95"][0] > 1 and not regressions}
