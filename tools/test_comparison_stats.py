import copy
import unittest
from comparison.stats import paired, summarize


def records(modes=None):
    modes = modes or ["native_inline", "baseline_object", "specialized_object", "plan_baseline", "plan_available",
             "highway_static", "highway_dynamic", "fearless_static", "fearless_dynamic"]
    rows = [{"type": "metadata", "modes": modes, "rounds": 4, "iterations": 10, "expected": 3, "first_resolve_ns": 100}]
    for round_index in range(4):
        for position in range(len(modes)):
            index = (round_index + (position if round_index % 2 == 0 else len(modes) - 1 - position)) % len(modes)
            rows.append({"type": "sample", "mode": modes[index], "round": round_index, "position": position,
                         "ns": 200 if modes[index] == "plan_available" else 100, "iterations": 10, "result": 30})
        rows.append({"type": "resolve", "round": round_index, "ns": 100})
    return rows


class ComparisonStatsTests(unittest.TestCase):
    def test_constant_paired_speedup_has_exact_interval(self):
        result = paired([100, 200, 300], [50, 100, 150])
        self.assertEqual(result["ci95"], [2, 2])
        self.assertEqual(result["median_speedup"], 2)

    def test_ratio_uses_pairs_instead_of_unpaired_medians(self):
        self.assertEqual(paired([1, 2, 300], [1, 100, 150])["median_speedup"], 1)

    def test_matrix_reports_a_real_regression(self):
        result = summarize(records())
        self.assertEqual(result["paired"]["plan_baseline/plan_available"]["ci95"], [.5, .5])
        self.assertEqual(result["timings"]["plan_available"]["median_ns"], 20)

    def test_missing_samples_are_rejected(self):
        rows = records()
        del rows[1]
        with self.assertRaisesRegex(ValueError, "incomplete sample"):
            summarize(rows)

    def test_duplicate_and_reordered_samples_are_rejected(self):
        rows = records()
        rows[2] = copy.deepcopy(rows[1])
        with self.assertRaisesRegex(ValueError, "order"):
            summarize(rows)

    def test_wrong_checksums_are_rejected(self):
        rows = records()
        rows[1]["result"] = 29
        with self.assertRaisesRegex(ValueError, "checksum"):
            summarize(rows)

    def test_lexical_requires_output_verification_on_every_sample(self):
        rows = records()
        rows[0].update(kernel="lexicalMeans", bitwise_output_validation=True)
        for row in rows:
            if row["type"] == "sample": row["output_verified"] = True
        self.assertEqual(summarize(rows)["metadata"]["kernel"], "lexicalMeans")
        del rows[1]["output_verified"]
        with self.assertRaisesRegex(ValueError, "verified output"):
            summarize(rows)

    def test_lexical_rejects_metadata_without_bitwise_validation(self):
        rows = records()
        rows[0]["kernel"] = "lexicalMeans"
        with self.assertRaisesRegex(ValueError, "bitwise"):
            summarize(rows)

    def test_crc_reports_only_implemented_library_comparisons(self):
        rows = records(["native_inline", "baseline_object", "specialized_object", "plan_baseline", "plan_available", "highway_static", "highway_dynamic", "highway_native"])
        rows[0]["kernel"] = "ieee"
        result = summarize(rows)
        self.assertIn("highway_static/highway_dynamic", result["paired"])
        self.assertNotIn("fearless_static/fearless_dynamic", result["paired"])

    def test_direct_plan_can_have_zero_resolution_time(self):
        rows = records()
        rows[0].update(mode="direct", first_resolve_ns=0)
        for row in rows:
            if row["type"] == "resolve": row["ns"] = 0
        self.assertEqual(summarize(rows)["resolve"]["median_ns"], 0)

    def test_runtime_zero_resolution_time_is_rejected(self):
        rows = records()
        rows[0]["mode"] = "runtime"
        for row in rows:
            if row["type"] == "resolve": row["ns"] = 0
        with self.assertRaisesRegex(ValueError, "resolution"):
            summarize(rows)

    def test_huffman_requires_verified_output(self):
        rows = records()
        rows[0].update(kernel="huffman", output_validation=True)
        for row in rows:
            if row["type"] == "sample": row["output_verified"] = True
        self.assertEqual(summarize(rows)["metadata"]["kernel"], "huffman")
        del rows[1]["output_verified"]
        with self.assertRaisesRegex(ValueError, "verified output"):
            summarize(rows)


if __name__ == "__main__":
    unittest.main()
