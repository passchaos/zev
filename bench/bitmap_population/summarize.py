#!/usr/bin/env python3
"""Read-only paired summaries for the fixed bitmap old/new candidate experiment."""
import argparse
import csv
import math
import pathlib
import re
import statistics
import sys
from collections import defaultdict
from dataclasses import dataclass
from itertools import product

LENGTHS = (1, 63, 511, 1023, 1031, 1032, 1033, 2056, 2057, 2073, 4096, 32768, 1048579)
PATTERNS = ('null', 'full', 'random', 'zero_prefix', 'zero_first_word')
BIT_OFFSETS = (0, 7)
APIS = ('population', 'compress_u32')
SLOTS = ('old', 'aa', 'new')
LAYOUTS = ('old_new', 'new_old')
ORDERS = (
    ('old', 'aa', 'new'), ('aa', 'new', 'old'), ('new', 'old', 'aa'),
    ('new', 'aa', 'old'), ('aa', 'old', 'new'), ('old', 'new', 'aa'),
)
FIELDS = [
    'schema_version', 'mode', 'layout', 'process_id', 'cpu', 'api', 'n', 'pattern',
    'bit_offset', 'byte_offset', 'round', 'position', 'slot', 'iterations',
    'elapsed_ns', 'ns_per_call', 'expected', 'return_checksum', 'content_checksum',
    'function_address', 'timer_address', 'bitmap_address',
]
SUMMARY_FIELDS = [
    'layout', 'cpu', 'api', 'n', 'pattern', 'bit_offset', 'byte_offset', 'processes',
    'rounds_per_process', 'paired_speedup_median', 'paired_process_min',
    'paired_process_max', 'aa_ratio_median', 'aa_process_min', 'aa_process_max',
]
CASES = frozenset(product(APIS, LENGTHS, PATTERNS, BIT_OFFSETS))
UINT64_MODULUS = 1 << 64


def _unsigned(row, field):
    if not re.fullmatch(r'[0-9]+', row[field]):
        raise ValueError(f'{field} must be an unsigned decimal integer')
    return int(row[field])


def _address(row, field):
    if not re.fullmatch(r'0x[0-9a-fA-F]+', row[field]):
        raise ValueError(f'{field} must be a nonzero 0x hexadecimal address')
    value = int(row[field], 16)
    if value == 0:
        raise ValueError(f'{field} must be a nonzero 0x hexadecimal address')
    return value


def _check_round_count(rounds):
    if type(rounds) is not int or rounds <= 0 or rounds % len(ORDERS):
        raise ValueError('rounds must be a positive multiple of 6')


def _positive_finite(value, description):
    if not math.isfinite(value) or value <= 0:
        raise ValueError(f'{description} must be finite and positive')
    return value


@dataclass(frozen=True)
class _Sample:
    case: tuple
    round_no: int
    slot: str
    invariants: tuple
    ns_per_call: float
    function_address: int
    timer_address: int


def _parse_sample(row):
    if None in row or any(value is None for value in row.values()):
        raise ValueError('invalid CSV row width')
    if row['schema_version'] != '1' or row['mode'] != 'timing':
        raise ValueError('requires schema_version=1 and mode=timing')
    if row['layout'] not in LAYOUTS:
        raise ValueError('invalid layout')
    for field in ('process_id', 'cpu'):
        if not row[field] or row[field] != row[field].strip():
            raise ValueError(f'{field} must be a nonempty identity without surrounding whitespace')
    case = row['api'], _unsigned(row, 'n'), row['pattern'], _unsigned(row, 'bit_offset')
    if case not in CASES or _unsigned(row, 'byte_offset') != 1:
        raise ValueError('unexpected api/n/pattern/bit_offset/byte_offset matrix entry')
    round_no, position = (_unsigned(row, field) for field in ('round', 'position'))
    slot = row['slot']
    if position not in range(3) or slot != ORDERS[round_no % 6][position]:
        raise ValueError('slot/position does not match balanced round order')
    iterations, elapsed = (_unsigned(row, field) for field in ('iterations', 'elapsed_ns'))
    if iterations <= 0 or elapsed <= 0:
        raise ValueError('iterations and elapsed_ns must be positive')
    try:
        reported = float(row['ns_per_call'])
        actual = elapsed / iterations
    except (ValueError, OverflowError) as error:
        raise ValueError('invalid ns_per_call or elapsed_ns/iterations') from error
    _positive_finite(reported, 'ns_per_call')
    _positive_finite(actual, 'elapsed_ns/iterations')
    # Allow floating-point serialization/conversion roundoff, not rounded timings.
    # Derive ratios from elapsed/iterations so reporting precision cannot bias them.
    if not math.isclose(reported, actual, rel_tol=1e-12, abs_tol=0.0):
        raise ValueError('ns_per_call does not match elapsed_ns/iterations')
    expected, returned, content = (_unsigned(row, field) for field in
                                    ('expected', 'return_checksum', 'content_checksum'))
    if any(value >= UINT64_MODULUS for value in (expected, returned, content)):
        raise ValueError('expected and checksums must fit unsigned 64 bits')
    if expected > case[1]:
        raise ValueError('expected must not exceed n')
    if row['pattern'] == 'null' and expected != 0:
        raise ValueError('null pattern requires expected=0')
    if row['pattern'] == 'full' and expected != case[1]:
        raise ValueError('full pattern requires expected=n')
    if row['api'] == 'population' and content != 0:
        raise ValueError('population requires content_checksum=0')
    if returned != (expected * iterations) % UINT64_MODULUS:
        raise ValueError('return_checksum does not match expected*iterations modulo 2^64')
    function, timer, bitmap = (_address(row, field) for field in
                               ('function_address', 'timer_address', 'bitmap_address'))
    if bitmap % 64 != 1:
        raise ValueError('bitmap_address must have byte_offset=1 modulo 64')
    return _Sample(case, round_no, slot, (iterations, expected, content), actual, function, timer)


def _process_summary(path, rounds):
    """Validate one complete process/layout before reducing its paired rounds."""
    samples = defaultdict(dict)
    invariants, functions = {}, {}
    identity, timer_address = None, None
    round_indices = set()
    with path.open('r', newline='', encoding='utf-8') as stream:
        reader = csv.DictReader(stream, strict=True)
        if reader.fieldnames != FIELDS:
            raise ValueError(f'{path}: invalid CSV header (field order must match schema 1)')
        for row in reader:
            try:
                sample = _parse_sample(row)
                row_identity = row['layout'], row['process_id'], row['cpu']
                if identity is None:
                    identity, timer_address = row_identity, sample.timer_address
                if row_identity != identity:
                    raise ValueError('mixed layout/process_id/cpu identities within one input')
                if sample.timer_address != timer_address:
                    raise ValueError('timer_address must be shared by every row in one input')
                key = sample.round_no, sample.slot
                if key in samples[sample.case]:
                    raise ValueError(f'duplicate sample for case {sample.case}, round/slot {key}')
                if rounds is not None and sample.round_no >= rounds:
                    raise ValueError(f'round index exceeds configured rounds={rounds}')
                previous = invariants.setdefault(sample.case, sample.invariants)
                if previous != sample.invariants:
                    raise ValueError(f'inconsistent iterations/expected/content_checksum in case {sample.case}')
                function_key = row['api'], sample.slot
                if functions.setdefault(function_key, sample.function_address) != sample.function_address:
                    raise ValueError('function_address must remain constant per api/slot within one input')
                samples[sample.case][key] = sample.ns_per_call
                round_indices.add(sample.round_no)
            except ValueError as error:
                raise ValueError(f'{path}:{reader.line_num}: {error}') from error
    if samples.keys() != CASES:
        raise ValueError(f'{path}: incomplete case matrix; missing {len(CASES - samples.keys())} cases')
    inferred_rounds = len(round_indices)
    _check_round_count(inferred_rounds)
    if sorted(round_indices) != list(range(inferred_rounds)):
        raise ValueError(f'{path}: rounds must be contiguous from 0')
    if rounds is not None and inferred_rounds != rounds:
        raise ValueError(f'{path}: incomplete rounds; expected {rounds}, found {inferred_rounds}')
    cells = {}
    for case, values in samples.items():
        if len(values) != inferred_rounds * len(SLOTS):
            raise ValueError(f'{path}: incomplete round/slot matrix in case {case}')
        paired, aa_noise = [], []
        for round_no in range(inferred_rounds):
            old, aa, new = (values[round_no, slot] for slot in SLOTS)
            paired.append(_positive_finite(min(old, aa) / new, 'paired speedup'))
            aa_noise.append(_positive_finite(old / aa, 'A/A noise ratio'))
        cells[case] = (
            _positive_finite(statistics.median(paired), 'paired process median'),
            _positive_finite(statistics.median(aa_noise), 'A/A process median'),
        )
    for api in APIS:
        old, aa, new = (functions[api, slot] for slot in SLOTS)
        if old != aa or old == new:
            raise ValueError(f'{path}: {api} requires old/aa address equality and a distinct new address')
        if (old < new) != (identity[0] == 'old_new'):
            raise ValueError(f'{path}: {api} function address ordering does not match layout={identity[0]}')
    return identity, inferred_rounds, cells


def summarize(paths, rounds=None):
    """Return CSV-ready rows; use one equally weighted median per input process.

    With no explicit rounds, infer the count from the first complete input and
    require it for all inputs. Supply rounds to detect missing whole six-round
    blocks as well. CPUs and layouts are never pooled, and aa is never a candidate.
    """
    if rounds is not None:
        _check_round_count(rounds)
    identities = set()
    processes = defaultdict(list)
    for raw_path in paths:
        path = pathlib.Path(raw_path)
        identity, rounds, cells = _process_summary(path, rounds)
        process_layout = identity[:2]
        if process_layout in identities:
            raise ValueError(f'{path}: duplicate process/layout identity {process_layout}')
        identities.add(process_layout)
        for case, values in cells.items():
            processes[identity[0], identity[2], *case].append(values)
    if not identities:
        raise ValueError('at least one raw CSV input is required')
    rows = []
    for (layout, cpu, api, n, pattern, bit_offset), values in sorted(processes.items()):
        paired, aa_noise = zip(*values)
        rows.append(dict(zip(SUMMARY_FIELDS, (
            layout, cpu, api, n, pattern, bit_offset, 1, len(values), rounds,
            _positive_finite(statistics.median(paired), 'paired cross-process median'),
            min(paired), max(paired),
            _positive_finite(statistics.median(aa_noise), 'A/A cross-process median'),
            min(aa_noise), max(aa_noise),
        ))))
    return rows


def main(argv=None):
    parser = argparse.ArgumentParser(
        description=__doc__,
        epilog='Paired min(old,aa)/new and old/aa medians within each process, then '
               'medians across processes within each CPU/layout. Ratios >1 favor new; '
               'A/A measures noise only. Results describe only this fixed workload matrix.',
    )
    parser.add_argument('raw', type=pathlib.Path, nargs='+', help='complete process/layout CSV files')
    parser.add_argument('--rounds', type=int, help='expected rounds, a positive multiple of 6 '
                        '(default: infer from first input, then require the same count in all inputs)')
    args = parser.parse_args(argv)
    try:
        rows = summarize(args.raw, rounds=args.rounds)
    except (ValueError, OSError, csv.Error, UnicodeError) as error:
        parser.error(str(error))
    writer = csv.DictWriter(sys.stdout, fieldnames=SUMMARY_FIELDS, lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)


if __name__ == '__main__':
    main()
