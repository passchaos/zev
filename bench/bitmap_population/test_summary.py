import contextlib
import csv
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import summarize


class SummaryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='bitmap-summary-', dir='/tmp/opencode')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.path = self.root / 'process.csv'
        self.rows = self.fixture_rows()
        self.write_rows(self.rows)

    @staticmethod
    def fixture_rows(rounds=6, layout='old_new', process='101', cpu='2', times=None, iterations=10):
        rows = []
        for api in summarize.APIS:
            for n in summarize.LENGTHS:
                for pattern in summarize.PATTERNS:
                    for bit_offset in summarize.BIT_OFFSETS:
                        expected = 0 if pattern == 'null' else n if pattern == 'full' else n // 2
                        old_address = 0x1000 if api == 'population' else 0x2000
                        new_address = old_address + 0x100
                        if layout == 'new_old':
                            old_address, new_address = new_address, old_address
                        for round_no in range(rounds):
                            ns = dict(zip(summarize.SLOTS, times(round_no) if times else (30, 20, 10)))
                            for position, slot in enumerate(summarize.ORDERS[round_no % 6]):
                                elapsed = ns[slot] * iterations
                                rows.append({
                                    'schema_version': '1', 'mode': 'timing', 'layout': layout,
                                    'process_id': process, 'cpu': cpu, 'api': api, 'n': str(n),
                                    'pattern': pattern, 'bit_offset': str(bit_offset), 'byte_offset': '1',
                                    'round': str(round_no), 'position': str(position), 'slot': slot,
                                    'iterations': str(iterations), 'elapsed_ns': str(elapsed),
                                    'ns_per_call': format(elapsed / iterations, '.17g'),
                                    'expected': str(expected),
                                    'return_checksum': str((expected * iterations) % (1 << 64)),
                                    'content_checksum': str(0 if api == 'population' else 123456789),
                                    'function_address': hex(new_address if slot == 'new' else old_address),
                                    'timer_address': '0x3000', 'bitmap_address': '0x4001',
                                })
        return rows

    def write_rows(self, rows, path=None, fields=None):
        path = path or self.path
        with path.open('w', newline='', encoding='utf-8') as stream:
            writer = csv.DictWriter(stream, fieldnames=fields or summarize.FIELDS)
            writer.writeheader()
            writer.writerows(rows)
        return path

    def mutate(self, operation):
        rows = [dict(row) for row in self.rows]
        operation(rows)
        self.write_rows(rows)

    def assert_invalid(self, message=None, paths=None, rounds=None):
        with self.assertRaisesRegex(ValueError, message or '.'):
            summarize.summarize(paths or [self.path], rounds=rounds)

    def test_schema_and_fixed_matrix(self):
        self.assertEqual(summarize.FIELDS, (
            'schema_version,mode,layout,process_id,cpu,api,n,pattern,bit_offset,byte_offset,'
            'round,position,slot,iterations,elapsed_ns,ns_per_call,expected,return_checksum,'
            'content_checksum,function_address,timer_address,bitmap_address').split(','))
        self.assertEqual(summarize.SUMMARY_FIELDS, (
            'layout,cpu,api,n,pattern,bit_offset,byte_offset,processes,rounds_per_process,'
            'paired_speedup_median,paired_process_min,paired_process_max,aa_ratio_median,'
            'aa_process_min,aa_process_max').split(','))
        self.assertEqual(summarize.LENGTHS,
                         (1, 63, 511, 1023, 1031, 1032, 1033, 2056, 2057, 2073, 4096, 32768, 1048579))
        self.assertEqual(summarize.PATTERNS, ('null', 'full', 'random', 'zero_prefix', 'zero_first_word'))
        self.assertEqual(summarize.APIS, ('population', 'compress_u32'))
        self.assertEqual(summarize.BIT_OFFSETS, (0, 7))
        self.assertEqual(summarize.LAYOUTS, ('old_new', 'new_old'))
        self.assertEqual(len(self.rows), 4680)

    def test_balanced_orders(self):
        self.assertEqual(summarize.ORDERS, (
            ('old', 'aa', 'new'), ('aa', 'new', 'old'), ('new', 'old', 'aa'),
            ('new', 'aa', 'old'), ('aa', 'old', 'new'), ('old', 'new', 'aa')))
        for position in range(3):
            self.assertEqual(sorted(order[position] for order in summarize.ORDERS),
                             sorted(['old', 'aa', 'new'] * 2))

    def test_complete_matrix(self):
        cells = summarize.summarize([self.path])
        self.assertEqual(len(cells), 260)
        actual_cases = {(row['api'], row['n'], row['pattern'], row['bit_offset']) for row in cells}
        self.assertEqual(actual_cases, summarize.CASES)
        for row in cells:
            self.assertEqual(list(row), summarize.SUMMARY_FIELDS)
            self.assertEqual((row['layout'], row['cpu'], row['byte_offset'],
                              row['processes'], row['rounds_per_process']), ('old_new', '2', 1, 1, 6))
            for key in ('paired_speedup_median', 'paired_process_min', 'paired_process_max'):
                self.assertEqual(row[key], 2)
            for key in ('aa_ratio_median', 'aa_process_min', 'aa_process_max'):
                self.assertEqual(row[key], 1.5)

    def test_csv_row_order_is_not_measurement_position(self):
        expected = summarize.summarize([self.path])
        self.write_rows(reversed(self.rows))
        self.assertEqual(summarize.summarize([self.path]), expected)

    def test_cli_emits_only_csv_and_does_not_write_files(self):
        before_data = self.path.read_bytes()
        before_stat = self.path.stat()
        before_files = sorted(self.root.iterdir())
        output, errors = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            summarize.main(['--rounds', '6', str(self.path)])
        reader = csv.DictReader(io.StringIO(output.getvalue()))
        self.assertEqual(reader.fieldnames, summarize.SUMMARY_FIELDS)
        cells = list(reader)
        self.assertEqual(len(cells), 260)
        self.assertTrue(all(float(row['paired_speedup_median']) == 2 for row in cells))
        self.assertEqual(errors.getvalue(), '')
        self.assertEqual(self.path.read_bytes(), before_data)
        self.assertEqual(self.path.stat().st_mtime_ns, before_stat.st_mtime_ns)
        self.assertEqual(sorted(self.root.iterdir()), before_files)

    def test_executable_cli(self):
        result = subprocess.run([sys.executable, '-B', str(Path(summarize.__file__).resolve()),
                                 str(self.path)], capture_output=True, text=True, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(list(csv.DictReader(io.StringIO(result.stdout)))), 260)

    def test_cli_validation_is_atomic(self):
        invalid = self.write_rows(self.rows[:-1], self.root / 'incomplete.csv')
        output, errors = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            with self.assertRaises(SystemExit) as error:
                summarize.main([str(self.path), str(invalid)])
        self.assertEqual(error.exception.code, 2)
        self.assertEqual(output.getvalue(), '')
        self.assertIn('incomplete round/slot matrix', errors.getvalue())
        self.assertNotIn('Traceback', errors.getvalue())

    def test_no_inputs(self):
        with self.assertRaisesRegex(ValueError, 'at least one'):
            summarize.summarize([])
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as error:
            summarize.main([])
        self.assertEqual(error.exception.code, 2)

    def test_cli_missing_file(self):
        with contextlib.redirect_stdout(io.StringIO()) as output, \
                contextlib.redirect_stderr(io.StringIO()) as errors:
            with self.assertRaises(SystemExit) as error:
                summarize.main([str(self.root / 'absent.csv')])
        self.assertEqual(error.exception.code, 2)
        self.assertEqual(output.getvalue(), '')
        self.assertIn('absent.csv', errors.getvalue())

    def test_pairs_precede_time_aggregation(self):
        old = (10, 10, 100, 100, 100, 100)
        new = (1, 10, 10, 10, 100, 100)
        self.write_rows(self.fixture_rows(times=lambda r: (old[r], old[r], new[r])))
        # Paired ratios are 10,1,10,10,1,1; independent timing medians would give 10.
        for row in summarize.summarize([self.path]):
            self.assertEqual(row['paired_speedup_median'], 5.5)
            self.assertEqual(row['aa_ratio_median'], 1)

    def test_aa_is_only_a_control_and_min_is_selected_per_round(self):
        self.write_rows(self.fixture_rows(times=lambda r: (30, 10, 20) if r < 3 else (10, 30, 20)))
        for row in summarize.summarize([self.path]):
            # new loses to the faster A every round. AA never becomes a candidate,
            # and min(median(old), median(aa)) would incorrectly report a tie.
            self.assertEqual(row['paired_speedup_median'], 0.5)
            self.assertAlmostEqual(row['aa_ratio_median'], (3 + 1 / 3) / 2)

    def test_process_medians_are_equally_weighted_and_ranges_are_process_ranges(self):
        first_ratios = (1, 1, 1, 1, 100, 100)
        second_ratios = (2, 2, 3, 3, 3, 3)
        self.write_rows(self.fixture_rows(times=lambda r: (2 * first_ratios[r], first_ratios[r], 1)))
        other = self.write_rows(self.fixture_rows(
            process='102', cpu='2', times=lambda r: (4 * second_ratios[r], second_ratios[r], 1)),
            self.root / 'other.csv')
        for row in summarize.summarize([other, self.path]):
            self.assertEqual(row['processes'], 2)
            # Median(1,3)=2; pooling all 12 paired rounds would produce 2.5.
            self.assertEqual(row['paired_speedup_median'], 2)
            self.assertEqual((row['paired_process_min'], row['paired_process_max']), (1, 3))
            self.assertEqual(row['aa_ratio_median'], 3)
            self.assertEqual((row['aa_process_min'], row['aa_process_max']), (2, 4))

    def test_cpus_are_separate_in_aggregation_and_csv(self):
        same_cpu = self.write_rows(self.fixture_rows(process='102', times=lambda r: (70, 40, 10)),
                                   self.root / 'same-cpu.csv')
        other_cpu = self.write_rows(self.fixture_rows(
            process='103', cpu='7', times=lambda r: (90, 80, 10)), self.root / 'other-cpu.csv')
        paths = [self.path, same_cpu, other_cpu]
        cells = summarize.summarize(paths)
        self.assertEqual(len(cells), 520)
        self.assertEqual({row['cpu'] for row in cells}, {'2', '7'})
        for row in cells:
            self.assertEqual(row['layout'], 'old_new')
            if row['cpu'] == '2':
                self.assertEqual(row['processes'], 2)
                self.assertEqual(row['paired_speedup_median'], 3)
                self.assertEqual((row['paired_process_min'], row['paired_process_max']), (2, 4))
                self.assertEqual(row['aa_ratio_median'], 1.625)
                self.assertEqual((row['aa_process_min'], row['aa_process_max']), (1.5, 1.75))
            else:
                self.assertEqual(row['processes'], 1)
                self.assertEqual(row['paired_speedup_median'], 8)
                self.assertEqual((row['paired_process_min'], row['paired_process_max']), (8, 8))
                self.assertEqual(row['aa_ratio_median'], 1.125)
                self.assertEqual((row['aa_process_min'], row['aa_process_max']), (1.125, 1.125))
        with contextlib.redirect_stdout(io.StringIO()) as output:
            summarize.main([str(path) for path in paths])
        reader = csv.DictReader(io.StringIO(output.getvalue()))
        self.assertEqual(reader.fieldnames[:2], ['layout', 'cpu'])
        self.assertEqual(list(reader), [{key: str(value) for key, value in row.items()} for row in cells])

    def test_layouts_are_separate_and_identity_includes_layout(self):
        other = self.write_rows(self.fixture_rows(layout='new_old', times=lambda r: (70, 40, 10)),
                                self.root / 'reversed.csv')
        cells = summarize.summarize([self.path, other])
        self.assertEqual(len(cells), 520)
        for row in cells:
            self.assertEqual(row['processes'], 1)
            self.assertEqual(row['paired_speedup_median'], 2 if row['layout'] == 'old_new' else 4)
            self.assertEqual(row['aa_ratio_median'], 1.5 if row['layout'] == 'old_new' else 1.75)

    def test_duplicate_input_identities(self):
        copy = self.write_rows(self.rows, self.root / 'copy.csv')
        different_cpu = self.write_rows(self.fixture_rows(cpu='7'), self.root / 'other-cpu.csv')
        for other in (self.path, copy, different_cpu):
            with self.subTest(other=other):
                self.assert_invalid('duplicate process/layout identity', paths=[self.path, other])

    def test_one_identity_per_file(self):
        for field, value in (('layout', 'new_old'), ('process_id', '102'), ('cpu', '7')):
            with self.subTest(field=field):
                self.mutate(lambda rows: rows[1].__setitem__(field, value))
                self.assert_invalid('mixed layout/process_id/cpu')

    def test_missing_case_or_sample(self):
        mutations = (
            (lambda rows: rows.pop(), 'incomplete round/slot matrix'),
            (lambda rows: rows.__delitem__(slice(0, 18)), 'incomplete case matrix'),
            (lambda rows: rows.__delitem__(slice(0, 3)), 'incomplete round/slot matrix'),
            (lambda rows: rows.__setitem__(slice(None), [r for r in rows if r['slot'] != 'aa']),
             'incomplete round/slot matrix'),
        )
        for mutate, message in mutations:
            with self.subTest(message=message):
                self.mutate(mutate)
                self.assert_invalid(message)

    def test_duplicate_sample(self):
        self.mutate(lambda rows: rows.insert(10, dict(rows[0])))
        self.assert_invalid('duplicate sample')

    def test_round_configuration_and_inference(self):
        self.write_rows(self.fixture_rows(rounds=12))
        for configured in (None, 12):
            cells = summarize.summarize([self.path], rounds=configured)
            self.assertTrue(all(row['rounds_per_process'] == 12 for row in cells))
        self.assert_invalid('exceeds configured rounds=6', rounds=6)
        for invalid in (0, -6, 1, 7, True, 6.0):
            with self.subTest(rounds=invalid):
                self.assert_invalid('positive multiple of 6', rounds=invalid)

    def test_explicit_rounds_detect_missing_whole_blocks(self):
        self.assert_invalid('incomplete rounds', rounds=12)
        other = self.write_rows(self.fixture_rows(rounds=12, process='102'), self.root / 'longer.csv')
        self.assert_invalid('configured rounds', paths=[self.path, other])
        self.assert_invalid('incomplete rounds', paths=[other, self.path])

    def test_inferred_rounds_must_be_multiple_of_six(self):
        self.write_rows(self.fixture_rows(rounds=5))
        self.assert_invalid('positive multiple of 6')

    def test_rounds_must_start_at_zero_and_be_contiguous(self):
        for shift in (1, 6):
            with self.subTest(shift=shift):
                def mutate(rows):
                    for row in rows:
                        round_no = int(row['round']) + shift
                        row['round'] = str(round_no)
                        row['position'] = str(summarize.ORDERS[round_no % 6].index(row['slot']))
                self.mutate(mutate)
                self.assert_invalid('contiguous from 0')

    def test_invalid_protocol_fields(self):
        invalid = (
            ('schema_version', '2'), ('schema_version', '01'), ('mode', 'check'),
            ('layout', 'other'), ('process_id', ''), ('cpu', ' '),
            ('api', 'compress_u64'), ('n', '1024'), ('pattern', 'sparse'),
            ('bit_offset', '1'), ('byte_offset', '0'), ('byte_offset', '7'),
            ('round', '-1'), ('round', '1.0'), ('position', '3'),
            ('position', '1'), ('slot', 'candidate'), ('slot', 'aa'),
        )
        for field, value in invalid:
            with self.subTest(field=field, value=value):
                self.mutate(lambda rows: rows[0].__setitem__(field, value))
                self.assert_invalid()

    def test_case_invariants(self):
        for field in ('iterations', 'expected', 'content_checksum'):
            with self.subTest(field=field):
                def mutate(rows):
                    row = next(row for row in rows if row['api'] == 'compress_u32' and
                               row['pattern'] == 'random' and row['slot'] == 'aa')
                    row[field] = str(int(row[field]) + 1)
                    row['return_checksum'] = str(int(row['expected']) * int(row['iterations']) % (1 << 64))
                    row['elapsed_ns'] = str(20 * int(row['iterations']))
                    row['ns_per_call'] = '20'
                self.mutate(mutate)
                self.assert_invalid('inconsistent iterations/expected/content_checksum')

    def test_expected_cannot_exceed_n(self):
        for api in summarize.APIS:
            for pattern in summarize.PATTERNS:
                with self.subTest(api=api, pattern=pattern):
                    def mutate(rows):
                        for row in rows:
                            if row['api'] == api and row['pattern'] == pattern:
                                row['expected'] = str(int(row['n']) + 1)
                                row['return_checksum'] = str(
                                    int(row['expected']) * int(row['iterations']) % (1 << 64))
                    self.mutate(mutate)
                    self.assert_invalid('expected must not exceed n')

    def test_null_and_full_expected_values(self):
        for api in summarize.APIS:
            for pattern, expected, message in (
                    ('null', '1', 'null pattern requires expected=0'),
                    ('full', '0', 'full pattern requires expected=n')):
                with self.subTest(api=api, pattern=pattern):
                    def mutate(rows):
                        for row in rows:
                            if row['api'] == api and row['pattern'] == pattern:
                                row['expected'] = expected
                                row['return_checksum'] = str(int(expected) * int(row['iterations']))
                    self.mutate(mutate)
                    self.assert_invalid(message)

    def test_population_content_checksum_must_be_zero(self):
        for content in ('1', str((1 << 64) - 1)):
            with self.subTest(content=content):
                def mutate(rows):
                    for row in rows:
                        if row['api'] == 'population':
                            row['content_checksum'] = content
                self.mutate(mutate)
                self.assert_invalid('population requires content_checksum=0')

    def test_wrapping_return_checksum(self):
        self.write_rows(self.fixture_rows(iterations=(1 << 63) + 1))
        self.assertEqual(len(summarize.summarize([self.path])), 260)
        self.mutate(lambda rows: rows[0].__setitem__('return_checksum', '1'))
        self.assert_invalid('return_checksum does not match')

    def test_checksum_integer_domains(self):
        for field in ('expected', 'return_checksum', 'content_checksum'):
            for value in ('-1', '0x12', '1.5', str(1 << 64)):
                with self.subTest(field=field, value=value):
                    self.mutate(lambda rows: rows[0].__setitem__(field, value))
                    self.assert_invalid('unsigned')

    def test_positive_elapsed_and_iterations(self):
        for field in ('elapsed_ns', 'iterations'):
            for value in ('0', '-1', 'NaN', 'Inf', '1.0', '', ' 10'):
                with self.subTest(field=field, value=value):
                    self.mutate(lambda rows: rows[0].__setitem__(field, value))
                    self.assert_invalid()

    def test_invalid_per_call_timings(self):
        for value in ('NaN', 'Inf', '-Inf', '0', '-1', 'not-a-time', '29.99', '30.0000001'):
            with self.subTest(value=value):
                self.mutate(lambda rows: rows[0].__setitem__('ns_per_call', value))
                self.assert_invalid('ns_per_call')

    def test_fractional_ns_per_call_round_trip(self):
        def mutate(rows):
            for row in rows:
                row['elapsed_ns'] = str(int(row['elapsed_ns']) + 1)
                row['ns_per_call'] = format(int(row['elapsed_ns']) / int(row['iterations']), '.17g')
        self.mutate(mutate)
        for row in summarize.summarize([self.path]):
            self.assertAlmostEqual(row['paired_speedup_median'], 20.1 / 10.1)
            self.assertAlmostEqual(row['aa_ratio_median'], 30.1 / 20.1)

    def test_nonfinite_derived_ratio(self):
        def mutate(rows):
            for row in rows[:18]:
                row['iterations'] = str(10 ** 310)
                row['elapsed_ns'] = '1' if row['slot'] == 'new' else str(10 ** 310)
                row['ns_per_call'] = '1e-310' if row['slot'] == 'new' else '1'
        self.mutate(mutate)
        self.assert_invalid('paired speedup must be finite and positive')

    def test_symbol_aliases(self):
        for slot, address in (('aa', '0x1200'), ('new', '0x1000')):
            with self.subTest(slot=slot):
                def mutate(rows):
                    for row in rows:
                        if row['api'] == 'population' and row['slot'] == slot:
                            row['function_address'] = address
                self.mutate(mutate)
                self.assert_invalid('old/aa address equality and a distinct new address')

    def test_address_order_must_match_layout_for_each_api(self):
        for layout in summarize.LAYOUTS:
            for api in summarize.APIS:
                with self.subTest(layout=layout, api=api):
                    rows = self.fixture_rows(layout=layout)
                    for row in rows:
                        if row['api'] == api:
                            old, new = (0x1200, 0x1000) if layout == 'old_new' else (0x1000, 0x1200)
                            row['function_address'] = hex(new if row['slot'] == 'new' else old)
                    self.write_rows(rows)
                    self.assert_invalid(f'{api} function address ordering does not match layout={layout}')

    def test_constant_symbol_address_per_api_and_slot(self):
        self.mutate(lambda rows: rows[0].__setitem__('function_address', '0x1200'))
        self.assert_invalid('function_address must remain constant')

    def test_shared_timer_across_cases_and_apis(self):
        for index in (1, -1):
            with self.subTest(index=index):
                self.mutate(lambda rows: rows[index].__setitem__('timer_address', '0x3100'))
                self.assert_invalid('timer_address must be shared')

    def test_nonzero_hex_addresses(self):
        for field in ('function_address', 'timer_address', 'bitmap_address'):
            for value in ('0x0', '0', '4097', '0x', '0xNO', '-0x1', '0x1.0', ' 0x4001'):
                with self.subTest(field=field, value=value):
                    self.mutate(lambda rows: rows[0].__setitem__(field, value))
                    self.assert_invalid(f'{field} must be a nonzero 0x hexadecimal address')

    def test_address_equality_is_numeric(self):
        def mutate(rows):
            for row in rows:
                row['function_address'] = '0xA100' if row['slot'] == 'new' else (
                    '0x00a000' if row['slot'] == 'aa' else '0xA000')
                row['timer_address'] = '0x0000B000' if int(row['round']) % 2 else '0xb000'
                row['bitmap_address'] = '0xC001'
        self.mutate(mutate)
        self.assertEqual(len(summarize.summarize([self.path])), 260)

    def test_bitmap_pointer_matches_byte_offset(self):
        for address in ('0x4000', '0x4002', '0x4007', '0x4040'):
            with self.subTest(address=address):
                self.mutate(lambda rows: rows[0].__setitem__('bitmap_address', address))
                self.assert_invalid('byte_offset=1 modulo 64')

    def test_exact_header(self):
        data = self.path.read_text()
        header, rest = data.split('\n', 1)
        for replacement in (header.replace('elapsed_ns', 'duration_ns'), header + ',extra',
                            ','.join(reversed(summarize.FIELDS)), header.replace('cpu,', ''),
                            header.replace('cpu,', 'layout,')):
            with self.subTest(header=replacement):
                self.path.write_text(replacement + '\n' + rest)
                self.assert_invalid('invalid CSV header')

    def test_csv_row_width(self):
        data = self.path.read_text().splitlines()
        for replacement in (data[1] + ',extra', data[1].rsplit(',', 1)[0]):
            with self.subTest(row=replacement):
                self.path.write_text('\n'.join([data[0], replacement, *data[2:]]) + '\n')
                self.assert_invalid('invalid CSV row width')

    def test_empty_input_and_header_only(self):
        for text in ('', ','.join(summarize.FIELDS) + '\n'):
            with self.subTest(text=text):
                self.path.write_text(text)
                self.assert_invalid('CSV header|incomplete case matrix')

    def test_cli_rejects_malformed_csv_and_encoding(self):
        for data in ((','.join(summarize.FIELDS) + '\n"unterminated').encode(), b'\xff'):
            with self.subTest(data=data):
                self.path.write_bytes(data)
                with contextlib.redirect_stdout(io.StringIO()) as output, \
                        contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as error:
                        summarize.main([str(self.path)])
                self.assertEqual(error.exception.code, 2)
                self.assertEqual(output.getvalue(), '')


if __name__ == '__main__':
    unittest.main()
