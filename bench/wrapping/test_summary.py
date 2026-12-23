import contextlib
import csv
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest

import summarize


class SummaryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='wrapping-summary-', dir='/tmp/opencode')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name) / 'raw'
        self.root.mkdir()
        self.metadata = {'cpus': [2], 'rounds': 12, 'processes': 1,
                         'cxx_label': 'test-cxx', 'raw_sha256': {}}
        self.metadata_path = self.root.parent / 'metadata.json'
        self.fields = ['length', 'round', 'offset', 'order', 'iterations'] + [
            kind + '_ns' for kind in summarize.KINDS]
        for layout in ('primary', 'reversed'):
            self.write_samples(f'test-cxx-{layout}-cpu2-p0.csv')
        self.primary = self.root / 'test-cxx-primary-cpu2-p0.csv'

    def save_metadata(self):
        self.metadata_path.write_text(json.dumps(self.metadata))

    def update_hash(self, path):
        self.metadata['raw_sha256'][path.name] = hashlib.sha256(path.read_bytes()).hexdigest()
        self.save_metadata()

    def write_samples(self, name, rounds=12):
        path = self.root / name
        with path.open('w', newline='') as stream:
            writer = csv.DictWriter(stream, fieldnames=self.fields)
            writer.writeheader()
            for length in sorted(summarize.LENGTHS):
                for round_no in range(rounds):
                    rotation = (round_no // 2) % 6
                    order = ''.join(str((rotation + (5 - i if round_no % 2 else i)) % 6)
                                    for i in range(6))
                    row = {'length': length, 'round': round_no, 'offset': 1, 'order': order,
                           'iterations': max(16, 131072 // (length + 1))}
                    row.update(dict(zip((kind + '_ns' for kind in summarize.KINDS),
                                        (30, 20, 10, 40, 50, 60))))
                    writer.writerow(row)
        self.update_hash(path)

    def mutate_primary(self, mutation):
        with self.primary.open() as stream:
            rows = list(csv.DictReader(stream))
        mutation(rows)
        with self.primary.open('w', newline='') as stream:
            writer = csv.DictWriter(stream, fieldnames=self.fields)
            writer.writeheader()
            writer.writerows(rows)
        # Invalid content must reach protocol/value checks, not fail its hash.
        self.update_hash(self.primary)

    def test_complete_matrix(self):
        self.assertEqual(len(summarize.LENGTHS), 52)
        files, cells = summarize.summarize(self.root)
        self.assertEqual(files, 2)
        self.assertEqual(len(cells), 104)
        for values in cells.values():
            self.assertEqual(values['old_ratio'], 2)
            self.assertEqual(values['best_ratio'], 4)
            self.assertEqual(values['aa'], 1.5)
            self.assertEqual(values['new_ns'], 10)
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            summarize.main([str(self.root)])
        self.assertIn('files=2, conditions=104', output.getvalue())
        self.assertIn('test-cxx-reversed CPU2', output.getvalue())

    def test_multiple_cpus_and_processes(self):
        self.metadata.update(cpus=[2, 5], processes=2)
        for layout in ('primary', 'reversed'):
            for cpu in self.metadata['cpus']:
                for process in range(2):
                    self.write_samples(f'test-cxx-{layout}-cpu{cpu}-p{process}.csv')
        files, cells = summarize.summarize(self.root)
        self.assertEqual(files, 8)
        self.assertEqual(len(cells), 208)

    def test_missing_metadata(self):
        self.metadata_path.unlink()
        with self.assertRaisesRegex(ValueError, 'metadata'):
            summarize.summarize(self.root)

    def test_required_metadata_fields(self):
        original = dict(self.metadata)
        for field in original:
            with self.subTest(field=field):
                self.metadata = {key: value for key, value in original.items() if key != field}
                self.save_metadata()
                with self.assertRaisesRegex(ValueError, 'metadata'):
                    summarize.summarize(self.root)

    def test_missing_file(self):
        self.primary.unlink()
        with self.assertRaisesRegex(ValueError, 'file matrix'):
            summarize.summarize(self.root)

    def test_extra_process(self):
        self.write_samples('test-cxx-primary-cpu2-p1.csv')
        with self.assertRaisesRegex(ValueError, 'file matrix'):
            summarize.summarize(self.root)

    def test_unexpected_cpu_layout_or_label(self):
        for name in ('test-cxx-primary-cpu3-p0.csv', 'test-cxx-other-cpu2-p0.csv',
                     'other-primary-cpu2-p0.csv'):
            with self.subTest(name=name):
                extra = self.root / name
                extra.write_bytes(self.primary.read_bytes())
                with self.assertRaisesRegex(ValueError, 'file matrix'):
                    summarize.summarize(self.root)
                extra.unlink()

    def test_hash_mismatch(self):
        self.primary.write_bytes(self.primary.read_bytes() + b'\n')
        with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
            summarize.summarize(self.root)

    def test_hash_matrix(self):
        original = dict(self.metadata['raw_sha256'])
        for hashes in ([], {}, {**original, 'unexpected.csv': '0' * 64}):
            with self.subTest(hashes=hashes):
                self.metadata['raw_sha256'] = hashes
                self.save_metadata()
                with self.assertRaisesRegex(ValueError, 'raw_sha256'):
                    summarize.summarize(self.root)

    def test_missing_round(self):
        self.mutate_primary(lambda rows: rows.pop(5))
        with self.assertRaisesRegex(ValueError, 'rounds'):
            summarize.summarize(self.root)

    def test_duplicate_round(self):
        self.mutate_primary(lambda rows: rows.insert(5, dict(rows[5])))
        with self.assertRaisesRegex(ValueError, 'rounds'):
            summarize.summarize(self.root)

    def test_inconsistent_file_rounds(self):
        self.write_samples(self.primary.name, rounds=24)
        with self.assertRaisesRegex(ValueError, 'metadata rounds=12'):
            summarize.summarize(self.root)

    def test_rounds_disagree_with_metadata(self):
        self.metadata['rounds'] = 24
        self.save_metadata()
        with self.assertRaisesRegex(ValueError, 'metadata rounds=24'):
            summarize.summarize(self.root)

    def test_missing_length(self):
        self.mutate_primary(lambda rows: rows.__setitem__(slice(None),
                                                         [row for row in rows if row['length'] != '0']))
        with self.assertRaisesRegex(ValueError, 'length matrix'):
            summarize.summarize(self.root)

    def test_sample_protocol(self):
        for field, invalid in (('offset', '0'), ('order', '543210'), ('iterations', '1')):
            with self.subTest(field=field):
                self.write_samples(self.primary.name)
                self.mutate_primary(lambda rows: rows[0].__setitem__(field, invalid))
                with self.assertRaisesRegex(ValueError, 'sample protocol'):
                    summarize.summarize(self.root)

    def test_nonfinite_or_nonpositive_times(self):
        for kind in summarize.KINDS:
            for invalid in ('NaN', 'Inf', '-Inf', '0', '-1'):
                with self.subTest(kind=kind, invalid=invalid):
                    self.write_samples(self.primary.name)
                    self.mutate_primary(lambda rows: rows[0].__setitem__(kind + '_ns', invalid))
                    with self.assertRaisesRegex(ValueError, 'non-finite or non-positive'):
                        summarize.summarize(self.root)


if __name__ == '__main__':
    unittest.main()
