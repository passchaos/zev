import copy
import unittest
from report import NAMES, summarize


class ReportTests(unittest.TestCase):
    def samples(self):
        rows = []
        for r in range(3):
            for p in range(len(NAMES)):
                mode = NAMES[(r + (p if r % 2 == 0 else len(NAMES) - 1 - p)) % len(NAMES)]
                ns = 100 if mode == "next_ordinary" else 200
                rows.append(dict(width=8, tokens=3, rows=32, offset=1, round=r,
                                 mode=mode, iterations=10, elapsed_ns=ns, verified=True))
        return rows

    def test_exact_paired_ratios(self):
        report = summarize(self.samples(), (8, 3, 32, 1), 3)
        for pair in report["paired"].values():
            self.assertEqual(pair["median_speedup"], 2)
            self.assertEqual(pair["ci95"], [2, 2])

    def test_missing_and_wrong_order(self):
        rows = self.samples()
        with self.assertRaises(ValueError):
            summarize(rows[:-1], (8, 3, 32, 1), 3)
        rows[0], rows[1] = rows[1], rows[0]
        with self.assertRaises(ValueError):
            summarize(rows, (8, 3, 32, 1), 3)

    def test_unverified_shape_and_zero_timing(self):
        for key, value in [("verified", False), ("offset", 2), ("elapsed_ns", 0), ("iterations", 0)]:
            rows = copy.deepcopy(self.samples())
            rows[0][key] = value
            with self.assertRaises(ValueError):
                summarize(rows, (8, 3, 32, 1), 3)


if __name__ == "__main__":
    unittest.main()
