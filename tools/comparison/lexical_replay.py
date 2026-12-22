"""Frozen Clef-Flash rows and benchmark decision checks."""
import gzip
import json
import struct

from freeze_hetu_lexical import HETU, MAGIC, MODEL, REQUESTS, VOCAB, WIDTH, mean, sha
from .stats import paired, summarize


THRESHOLDS = (None, 0, 12, 20)
ROUNDS, RUNS, CRITICAL_RUNS = 30, 5, 3
CRITICAL = ((7, 3, 32), (9, 3, 32), (4096, 1, 128), (4096, 6, 128), (4096, 11, 128),
            (4096, 12, 128), (4096, 13, 128), (4096, 19, 128), (4096, 20, 128), (4096, 21, 128),
            (4096, 24, 128), (8192, 4096, 4096))
REFERENCES = ("baseline_object", "specialized_object", "fixed8_inline", "native_inline", "native_fixed8",
              "highway_static", "highway_dynamic", "highway_native", "fearless_static", "fearless_dynamic")


def corpus(root):
    banks = {}
    sources = set()
    for split, requests in REQUESTS.items():
        manifest = json.loads((root / f"{split}.json").read_text())
        compressed = (root / f"{split}.bin.gz").read_bytes()
        data = gzip.decompress(compressed)
        if (manifest["hetu_commit"], manifest["model_commit"], manifest["split"], manifest["sha256"],
                manifest["compressed_sha256"], manifest["shape"]) != (HETU, MODEL, split, sha(data), sha(compressed), [VOCAB, WIDTH]):
            raise ValueError("incorrect frozen Hetu input")
        if tuple(dict.fromkeys(option["request"] for option in manifest["calls"])) != requests:
            raise ValueError("incorrect request split")
        width, vocab, rows, calls, offset = struct.unpack_from("<IIIII", data, 16)
        if data[:16] != MAGIC or (width, vocab, rows, calls, offset) != (WIDTH, VOCAB, len(manifest["rows"]),
                len(manifest["calls"]), manifest["tensor_file_offset"]):
            raise ValueError("incorrect model shape or row offset")
        position, weights = 36, {}
        for receipt in manifest["rows"]:
            token, = struct.unpack_from("<I", data, position)
            row = data[position + 4:position + 4 + WIDTH * 2]
            if token != receipt["token"] or token in weights or not 0 <= token < VOCAB or sha(row) != receipt["sha256"]:
                raise ValueError("invalid frozen model row")
            weights[token] = row
            position += 4 + WIDTH * 2
        spans = []
        for option in manifest["calls"]:
            count, = struct.unpack_from("<I", data, position)
            position += 4
            ids = list(struct.unpack_from(f"<{count}I", data, position))
            position += count * 4
            expected = data[position:position + WIDTH * 2]
            position += WIDTH * 2
            if ids != option["tokens"] or not count or sha(expected) != option["output_sha256"] or mean(weights, ids) != expected:
                raise ValueError("prepared option or independent mean differs")
            spans.append(count)
        if position != len(data):
            raise ValueError("trailing frozen Hetu bytes")
        sources.add((manifest["prepare_oracle_sha256"], manifest["header_sha256"], manifest["tensor_file_offset"]))
        banks[split] = (data, {"dataset_sha256": sha(data), "width": WIDTH, "rows": VOCAB, "fetched_rows": rows,
                              "tokens": sum(spans), "calls_per_iteration": calls, "expected": calls * WIDTH}, spans)
    if len(sources) != 1:
        raise ValueError("training and validation refer to different model tensors or prep oracles")
    return banks


def sample_stats(output, threshold, bank=None, geometry=None):
    result = summarize([json.loads(line) for line in output.splitlines()])
    meta = result["metadata"]
    if (meta["kernel"] != "lexicalMeans" or meta["rounds"] != ROUNDS or meta["prefer_from"] != threshold or
            meta["selected"] == "base" or not set((*REFERENCES, "plan_baseline", "plan_planned")) <= set(meta["modes"])):
        raise ValueError("lexical replay is missing an admitted object or reference")
    if bank:
        _, manifest, spans = bank
        extra = sum(threshold is not None and count >= threshold for count in spans)
        if any(meta[key] != value for key, value in manifest.items()) or meta["mode"] != "runtime" or meta["planned_routes"] != {"base": len(spans) - extra, "extra": extra}:
            raise ValueError("lexical output or runtime selection does not match the frozen case")
    elif (meta["width"], meta["tokens"], meta["rows"]) != geometry or meta["verified_inputs"] != 8580:
        raise ValueError("incorrect lexical critical shape or missing BF16 differential")
    return result


def choose(training):
    eligible = [row for row in training if row["threshold"] is not None and
                row["result"]["paired"]["plan_baseline/plan_planned"]["ci95"][0] > 1]
    chosen = max(eligible, key=lambda row: row["result"]["paired"]["plan_baseline/plan_planned"]["median_speedup"]) if eligible else training[0]
    return chosen["threshold"], min(REFERENCES, key=lambda mode: chosen["result"]["timings"][mode]["median_ns"])


def decide(training, validation, critical):
    threshold, reference = choose(training)
    timings = [row["result"]["timings"] for row in validation]
    candidate = [row["plan_planned"]["median_ns"] for row in timings]
    baseline = paired([row["plan_baseline"]["median_ns"] for row in timings], candidate)
    best = paired([row[reference]["median_ns"] for row in timings], candidate)
    regressions = [list(shape) for shape in CRITICAL if sum(tuple(row["shape"]) == shape and
                   row["result"]["paired"]["plan_baseline/plan_planned"]["ci95"][1] < 1 / 1.03 for row in critical) >= 2]
    return {"threshold": threshold, "reference": reference, "against_baseline": baseline, "against_best": best,
            "critical_regressions": regressions, "eligible": threshold is not None and best["ci95"][0] > 1 and not regressions}
