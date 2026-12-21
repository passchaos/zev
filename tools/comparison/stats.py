"""Validate interleaved samples and report paired bootstrap intervals."""
import math
import random
import statistics


def percentile(values, fraction):
    ordered = sorted(values)
    position = (len(ordered) - 1) * fraction
    low, high = math.floor(position), math.ceil(position)
    return ordered[low] + (ordered[high] - ordered[low]) * (position - low)


def paired(reference, candidate, resamples=2000):
    if len(reference) != len(candidate) or not reference:
        raise ValueError("paired samples must have equal nonzero length")
    if any(value <= 0 for value in reference + candidate):
        raise ValueError("timings must be positive")
    ratios = [a / b for a, b in zip(reference, candidate)]
    rng = random.Random(0x5E7)
    bootstrap = [statistics.median(rng.choices(ratios, k=len(ratios))) for _ in range(resamples)]
    return {"median_speedup": statistics.median(ratios),
            "ci95": [percentile(bootstrap, .025), percentile(bootstrap, .975)],
            "pairs": len(ratios), "bootstrap_resamples": resamples}


def summarize(rows):
    metadata = [row for row in rows if row["type"] == "metadata"]
    if len(metadata) != 1:
        raise ValueError("exactly one metadata record is required")
    info = metadata[0]
    lexical = info.get("kernel") == "lexicalMeans"
    huffman = info.get("kernel") == "huffman"
    if lexical and not info.get("bitwise_output_validation"):
        raise ValueError("lexical samples require bitwise output validation")
    if huffman and not info.get("output_validation"):
        raise ValueError("Huffman samples require output validation")
    modes, rounds = info["modes"], info["rounds"]
    samples = [row for row in rows if row["type"] == "sample"]
    if len(samples) != len(modes) * rounds:
        raise ValueError("incomplete sample matrix")
    by_mode = {mode: [None] * rounds for mode in modes}
    for index, row in enumerate(samples):
        if (lexical or huffman) and not row.get("output_verified"):
            raise ValueError("sample lacks verified output")
        round_index, position = divmod(index, len(modes))
        selected = (round_index + (position if round_index % 2 == 0 else len(modes) - 1 - position)) % len(modes)
        if (row["round"], row["position"], row["mode"]) != (round_index, position, modes[selected]):
            raise ValueError("sample order does not match the interleaving protocol")
        if row["ns"] <= 0 or row["iterations"] != info["iterations"] or row["result"] != info["expected"] * info["iterations"]:
            raise ValueError("invalid timing or checksum")
        by_mode[row["mode"]][round_index] = row["ns"] / row["iterations"]
    timings = {mode: {"median_ns": statistics.median(values), "p95_ns": percentile(values, .95), "samples": len(values)} for mode, values in by_mode.items()}
    pairs = {}
    for reference, candidate in [("baseline_object", "plan_baseline"), ("specialized_object", "plan_available"),
                                 ("plan_baseline", "plan_available"), ("highway_static", "highway_dynamic"),
                                 ("fearless_static", "fearless_dynamic")]:
        if reference in by_mode and candidate in by_mode:
            pairs[reference + "/" + candidate] = paired(by_mode[reference], by_mode[candidate])
    for candidate in modes:
        pairs["native_inline/" + candidate] = paired(by_mode["native_inline"], by_mode[candidate])
    if "plan_planned" in by_mode:
        pairs["plan_baseline/plan_planned"] = paired(by_mode["plan_baseline"], by_mode["plan_planned"])
    resolution = [row["ns"] for row in rows if row["type"] == "resolve"]
    if len(resolution) != rounds or any(value < 0 or (value == 0 and info.get("mode") != "direct") for value in resolution):
        raise ValueError("incomplete resolution samples")
    return {"metadata": info, "timings": timings, "paired": pairs,
            "resolve": {"first_ns": info["first_resolve_ns"], "median_ns": statistics.median(resolution), "p95_ns": percentile(resolution, .95)},
            "policy_promotion": "not_evaluated: frozen workload validation still required"}
