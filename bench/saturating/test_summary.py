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
        self.temporary = tempfile.TemporaryDirectory(prefix='saturating-summary-', dir='/tmp/opencode')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name) / 'raw'
        self.root.mkdir()
        self.metadata_path = self.root.parent / 'metadata.json'
        self.metadata = {
            'schema': 'zev.saturating-sum/1', 'selected': 'widetail',
            'baseline_commit': 'b' * 40, 'candidate_head': 'c' * 40,
            'candidate_status': '', 'highway_commit': summarize.HIGHWAY,
            'highway_clean': True, 'highway_path': '/fixture/highway',
            'zig': 'fixture-zig', 'cxx': 'fixture-cxx', 'cpu': 'fixture-cpu',
            'cpus': [2], 'rounds': 16, 'processes': 1, 'cxx_label': 'test-cxx',
            'layouts': list(summarize.LAYOUTS), 'round_indices': list(range(16)),
            'types': list(summarize.TYPES), 'patterns': list(summarize.PATTERNS),
            'lengths': sorted(summarize.LENGTHS), 'slots': list(summarize.KINDS),
            'timer': 'shared-per-type-indirect-loop-with-iteration-checksum/1',
            'build_only': False, 'raw_sha256': {},
        }
        for field, directory, names in (
                ('source_sha256', 'candidate', ['tools/benchmark_saturating.py', 'src/root.zig',
                                               'bench/saturating/bridge.zig', 'bench/saturating/api.h',
                                               'bench/saturating/driver.cc', 'bench/saturating/highway.cc',
                                               'bench/saturating/summarize.py']),
                ('baseline_sha256', 'baseline', ['src/root.zig']),
                ('build_sha256', 'build', ['primary', 'reversed', 'bridge.o', 'driver.o', 'highway.o',
                                          'primary.asm', 'reversed.asm', 'primary.symbols', 'reversed.symbols'])):
            self.metadata[field] = {}
            for name in names:
                path = self.root.parent / directory / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('identity fixture: ' + name)
                self.metadata[field][name] = self.digest(path)
        archive = self.root.parent / 'baseline.tar'
        archive.write_bytes(b'archive fixture')
        self.metadata['baseline_archive_sha256'] = self.digest(archive)
        commands = [['fixture-compiler', 'fixture-input']]
        path = self.root.parent / 'commands.json'
        path.write_text(json.dumps(commands))
        self.metadata.update(commands=commands, commands_sha256=self.digest(path))
        self.update_matrix()
        for layout in summarize.LAYOUTS:
            self.write_samples(f'test-cxx-{layout}-cpu2-p0.csv')
        self.primary = self.root / 'test-cxx-primary-cpu2-p0.csv'

    @staticmethod
    def digest(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    def update_matrix(self):
        self.metadata['sample_matrix'] = [
            {'file': f'test-cxx-{layout}-cpu{cpu}-p{process}.csv', 'layout': layout,
             'cpu': cpu, 'process': process}
            for process in range(self.metadata['processes']) for cpu in self.metadata['cpus']
            for layout in summarize.LAYOUTS]
        self.save_metadata()

    def save_metadata(self):
        self.metadata_path.write_text(json.dumps(self.metadata))

    def update_hash(self, path):
        self.metadata['raw_sha256'][path.name] = self.digest(path)
        self.save_metadata()

    def write_samples(self, name, rounds=16, times=None):
        path = self.root / name
        with path.open('w', newline='') as stream:
            writer = csv.DictWriter(stream, fieldnames=summarize.FIELDS)
            writer.writeheader()
            for kind in summarize.TYPES:
                for pattern in summarize.PATTERNS:
                    for length in sorted(summarize.LENGTHS):
                        for round_no in range(rounds):
                            row = {'type': kind, 'pattern': pattern, 'length': length,
                                   'round': round_no, 'iterations': max(16, 131072 // (length + 1)),
                                   'order': summarize.order(round_no)}
                            values = times(round_no) if times else (30, 20, 10, 40, 50, 60, 70, 80)
                            row.update(zip((k + '_ns' for k in summarize.KINDS), values))
                            writer.writerow(row)
        self.update_hash(path)

    def mutate_primary(self, mutation):
        with self.primary.open() as stream:
            rows = list(csv.DictReader(stream))
        mutation(rows)
        with self.primary.open('w', newline='') as stream:
            writer = csv.DictWriter(stream, fieldnames=summarize.FIELDS)
            writer.writeheader()
            writer.writerows(rows)
        self.update_hash(self.primary)

    def test_complete_matrix(self):
        self.assertEqual(len(summarize.LENGTHS), 52)
        files, cells = summarize.summarize(self.root)
        self.assertEqual(files, 2)
        self.assertEqual(len(cells), 624)
        for values in cells.values():
            self.assertEqual(values['old_ratio'], 2)
            self.assertEqual(values['best_ratio'], 4)
            self.assertEqual(values['sat_ratio'], 4)
            self.assertEqual(values['wide_ratio'], 7)
            self.assertEqual(values['aa'], 1.5)
            self.assertEqual(values['new_ns'], 10)
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            summarize.main([str(self.root)])
        self.assertIn('files=2, conditions=624', output.getvalue())
        self.assertIn('test-cxx-reversed CPU2 u16 fullrandom', output.getvalue())

    def test_multiple_cpus_and_processes(self):
        self.metadata.update(cpus=[2, 5], processes=3)
        self.update_matrix()
        for cell in self.metadata['sample_matrix']:
            ratio = (1, 3, 9)[cell['process']]
            self.write_samples(cell['file'], times=lambda r: (30 * ratio, 20 * ratio,
                               10 if r < 8 else 100, 80, 70, 60, 50, 40))
        files, cells = summarize.summarize(self.root)
        self.assertEqual(files, 12)
        self.assertEqual(len(cells), 1248)
        for values in cells.values():
            # Median of paired ratios, not ratio of independent time medians.
            self.assertAlmostEqual(values['old_ratio'], 3.3)
            self.assertAlmostEqual(values['best_ratio'], 2.2)
            self.assertEqual(values['new_ns'], 55)

    def test_best_is_selected_each_round(self):
        self.write_samples(self.primary.name, times=lambda r: (
            30 if r < 8 else 20, 20 if r < 8 else 30, 10,
            10 if r < 8 else 100, 100 if r < 8 else 10, 100, 100, 100))
        _, cells = summarize.summarize(self.root)
        for key, values in cells.items():
            if key[0].endswith('primary'):
                self.assertEqual(values['old_ratio'], 2)
                self.assertEqual(values['best_ratio'], 1)
                self.assertEqual(values['sat1_ns'], 55)

    def test_missing_metadata(self):
        self.metadata_path.unlink()
        with self.assertRaisesRegex(ValueError, 'metadata'):
            summarize.summarize(self.root)

    def test_required_metadata_fields(self):
        original = dict(self.metadata)
        for field in original:
            with self.subTest(field=field):
                self.metadata = {k: v for k, v in original.items() if k != field}
                self.save_metadata()
                with self.assertRaises(ValueError):
                    summarize.summarize(self.root)

    def test_named_followup_candidate(self):
        self.metadata['selected'] = 'short-chunks'
        self.save_metadata()
        files, cells = summarize.summarize(self.root)
        self.assertEqual(files, 2)
        self.assertTrue(cells)

    def test_invalid_metadata(self):
        original = dict(self.metadata)
        for field, value in (('cpus', []), ('cpus', [2, 2]), ('cpus', [True]),
                             ('rounds', 15), ('rounds', True), ('processes', 0),
                             ('cxx_label', '../bad'), ('round_indices', list(range(15))),
                             ('sample_matrix', []), ('selected', ''), ('selected', '../bad'),
                             ('selected', None), ('selected', 1), ('selected', 'x' * 65),
                             ('highway_clean', False), ('highway_commit', 'a' * 40),
                             ('layouts', ['primary']), ('types', ['u8']),
                             ('patterns', ['zero']), ('lengths', [0]), ('build_only', True)):
            with self.subTest(field=field, value=value):
                self.metadata = {**original, field: value}
                self.save_metadata()
                with self.assertRaisesRegex(ValueError, 'metadata'):
                    summarize.summarize(self.root)

    def test_missing_file(self):
        self.primary.unlink()
        with self.assertRaisesRegex(ValueError, 'file matrix'):
            summarize.summarize(self.root)

    def test_unexpected_file(self):
        for name in ('test-cxx-primary-cpu2-p1.csv', 'test-cxx-primary-cpu3-p0.csv',
                     'test-cxx-other-cpu2-p0.csv', 'other-primary-cpu2-p0.csv'):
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

    def test_invalid_hash(self):
        self.metadata['raw_sha256'][self.primary.name] = 'bad-hash'
        self.save_metadata()
        with self.assertRaisesRegex(ValueError, 'invalid SHA-256'):
            summarize.summarize(self.root)

    def test_identity_file_hashes(self):
        for relative in ('candidate/bench/saturating/driver.cc', 'candidate/src/root.zig',
                         'candidate/tools/benchmark_saturating.py', 'baseline/src/root.zig',
                         'build/primary', 'baseline.tar', 'commands.json'):
            with self.subTest(relative=relative):
                path = self.root.parent / relative
                data = path.read_bytes()
                path.write_bytes(data + b'changed')
                with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
                    summarize.summarize(self.root)
                path.write_bytes(data)

    def test_unhashed_identity_file(self):
        (self.root.parent / 'candidate/src/extra.zig').write_text('unrecorded input')
        with self.assertRaisesRegex(ValueError, 'identity file matrix'):
            summarize.summarize(self.root)

    def test_missing_identity_file(self):
        (self.root.parent / 'build/reversed').unlink()
        with self.assertRaisesRegex(ValueError, 'missing identity file'):
            summarize.summarize(self.root)

    def test_command_identity_disagreement(self):
        self.metadata['commands'] = [['other-compiler']]
        self.save_metadata()
        with self.assertRaisesRegex(ValueError, 'commands identity'):
            summarize.summarize(self.root)

    def test_unsafe_identity_path(self):
        self.metadata['source_sha256']['../outside'] = '0' * 64
        self.save_metadata()
        with self.assertRaisesRegex(ValueError, 'unsafe path'):
            summarize.summarize(self.root)

    def test_missing_round(self):
        self.mutate_primary(lambda rows: rows.pop(5))
        with self.assertRaisesRegex(ValueError, 'rounds'):
            summarize.summarize(self.root)

    def test_duplicate_round(self):
        self.mutate_primary(lambda rows: rows.insert(5, dict(rows[5])))
        with self.assertRaisesRegex(ValueError, 'rounds'):
            summarize.summarize(self.root)

    def test_out_of_order_round(self):
        self.mutate_primary(lambda rows: rows.__setitem__(slice(0, 2), rows[0:2][::-1]))
        with self.assertRaisesRegex(ValueError, 'out-of-order rounds'):
            summarize.summarize(self.root)

    def test_inconsistent_file_rounds(self):
        self.write_samples(self.primary.name, rounds=32)
        with self.assertRaisesRegex(ValueError, 'metadata rounds=16'):
            summarize.summarize(self.root)

    def test_rounds_disagree_with_metadata(self):
        self.metadata.update(rounds=32, round_indices=list(range(32)))
        self.save_metadata()
        with self.assertRaisesRegex(ValueError, 'metadata rounds=32'):
            summarize.summarize(self.root)

    def test_missing_cell(self):
        self.mutate_primary(lambda rows: rows.__setitem__(slice(None), [row for row in rows
                            if (row['type'], row['pattern'], row['length']) != ('u8', 'zero', '0')]))
        with self.assertRaisesRegex(ValueError, 'type/pattern/length matrix'):
            summarize.summarize(self.root)

    def test_unexpected_cell(self):
        for field, invalid in (('type', 'u32'), ('pattern', 'max'), ('length', '34')):
            with self.subTest(field=field):
                self.write_samples(self.primary.name)
                def mutation(rows):
                    rows[0][field] = invalid
                    rows[0]['iterations'] = str(max(16, 131072 // (int(rows[0]['length']) + 1)))
                self.mutate_primary(mutation)
                with self.assertRaisesRegex(ValueError, 'type/pattern/length matrix'):
                    summarize.summarize(self.root)

    def test_sample_protocol(self):
        for field, invalid in (('order', '76543210'), ('iterations', '1'), ('length', '-1'),
                               ('round', 'invalid')):
            with self.subTest(field=field):
                self.write_samples(self.primary.name)
                self.mutate_primary(lambda rows: rows[0].__setitem__(field, invalid))
                with self.assertRaisesRegex(ValueError, 'sample protocol'):
                    summarize.summarize(self.root)

    def test_header(self):
        data = self.primary.read_text().replace('old_ns', 'unexpected_ns', 1)
        self.primary.write_text(data)
        self.update_hash(self.primary)
        with self.assertRaisesRegex(ValueError, 'CSV header'):
            summarize.summarize(self.root)

    def test_row_width(self):
        data = self.primary.read_text().splitlines()
        data[1] += ',extra'
        self.primary.write_text('\n'.join(data) + '\n')
        self.update_hash(self.primary)
        with self.assertRaisesRegex(ValueError, 'CSV row width'):
            summarize.summarize(self.root)

    def test_nonfinite_or_nonpositive_times(self):
        for kind in summarize.KINDS:
            for invalid in ('NaN', 'Inf', '-Inf', '0', '-1'):
                with self.subTest(kind=kind, invalid=invalid):
                    self.write_samples(self.primary.name)
                    self.mutate_primary(lambda rows: rows[0].__setitem__(kind + '_ns', invalid))
                    with self.assertRaisesRegex(ValueError, 'non-finite or non-positive'):
                        summarize.summarize(self.root)

    def test_invalid_time_text(self):
        self.mutate_primary(lambda rows: rows[0].__setitem__('new_ns', 'not-a-time'))
        with self.assertRaisesRegex(ValueError, 'invalid sample time'):
            summarize.summarize(self.root)

    def test_ratio_overflow(self):
        self.mutate_primary(lambda rows: rows[0].__setitem__('new_ns', '1e-320'))
        with self.assertRaisesRegex(ValueError, 'derived ratio'):
            summarize.summarize(self.root)

    def test_order_balance(self):
        orders = [summarize.order(r) for r in range(16)]
        for r in range(0, 16, 2):
            self.assertEqual(orders[r], orders[r + 1][::-1])
        for pos in range(8):
            self.assertEqual(sorted(row[pos] for row in orders), sorted('01234567' * 2))


if __name__ == '__main__':
    unittest.main()
