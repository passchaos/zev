#!/usr/bin/env python3
"""Strict paired-round summaries for the bounded full-scan saturating benchmark."""
import argparse
import csv
import hashlib
import io
import json
import math
import pathlib
import re
import statistics
from collections import defaultdict

LENGTHS = set(range(34)) | {63, 64, 65, 127, 128, 129, 255, 256, 257,
                           1023, 1024, 1025, 8191, 8192, 8193, 65535, 65536, 65537}
TYPES = ('u8', 'u16')
PATTERNS = ('zero', 'sparse1', 'fullrandom')
KINDS = ('old', 'aa', 'new', 'sat1', 'sat2', 'sat4', 'wide1', 'wide4')
LAYOUTS = ('primary', 'reversed')
FIELDS = ['type', 'pattern', 'length', 'round', 'iterations', 'order'] + [k + '_ns' for k in KINDS]
HIGHWAY = 'cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66'


def order(round_no):
    rotation = (round_no // 2) % 8
    return ''.join(str((rotation + (7 - i if round_no % 2 else i)) % 8) for i in range(8))


def checked_hash(path, digest):
    if not isinstance(digest, str) or not re.fullmatch('[0-9a-f]{64}', digest):
        raise ValueError(f'invalid SHA-256 metadata for {path}')
    try:
        data = path.read_bytes()
    except OSError as error:
        raise ValueError(f'missing identity file: {path}') from error
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f'SHA-256 mismatch in {path}')
    return data


def check_identity(root, metadata):
    for field, directory, required in (
            ('source_sha256', 'candidate', {'tools/benchmark_saturating.py', 'src/root.zig',
                                            'bench/saturating/bridge.zig', 'bench/saturating/api.h',
                                            'bench/saturating/driver.cc', 'bench/saturating/highway.cc',
                                            'bench/saturating/summarize.py'}),
            ('baseline_sha256', 'baseline', {'src/root.zig'}),
            ('build_sha256', 'build', {'primary', 'reversed', 'bridge.o', 'driver.o', 'highway.o',
                                      'primary.asm', 'reversed.asm', 'primary.symbols', 'reversed.symbols'})):
        hashes = metadata.get(field)
        if not isinstance(hashes, dict) or not required.issubset(hashes):
            raise ValueError(f'metadata {field} missing identity inputs')
        for name, digest in hashes.items():
            relative = pathlib.PurePosixPath(name)
            if relative.is_absolute() or '..' in relative.parts or str(relative) != name:
                raise ValueError(f'metadata {field} contains unsafe path')
            checked_hash(root.parent / directory / name, digest)
        actual = {str(path.relative_to(root.parent / directory))
                  for path in (root.parent / directory).rglob('*') if path.is_file()}
        if hashes.keys() != actual:
            raise ValueError(f'metadata {field} does not cover the complete identity file matrix')
    checked_hash(root.parent / 'baseline.tar', metadata.get('baseline_archive_sha256'))
    data = checked_hash(root.parent / 'commands.json', metadata.get('commands_sha256'))
    try:
        commands = json.loads(data)
    except ValueError as error:
        raise ValueError('invalid commands identity') from error
    if (not isinstance(commands, list) or not commands or commands != metadata.get('commands') or
            any(not isinstance(command, list) or not command or
                any(not isinstance(arg, str) for arg in command) for command in commands)):
        raise ValueError('metadata commands identity mismatch')


def sample_matrix(root):
    metadata_path = root.parent / 'metadata.json'
    try:
        metadata = json.loads(metadata_path.read_text())
    except (OSError, ValueError) as error:
        raise ValueError(f'cannot read metadata: {metadata_path}') from error
    if not isinstance(metadata, dict):
        raise ValueError('metadata must be an object')
    for field, expected in (
            ('schema', 'zev.saturating-sum/1'),
            ('highway_commit', HIGHWAY), ('highway_clean', True), ('build_only', False),
            ('layouts', list(LAYOUTS)), ('types', list(TYPES)), ('patterns', list(PATTERNS)),
            ('lengths', sorted(LENGTHS)), ('slots', list(KINDS)),
            ('timer', 'shared-per-type-indirect-loop-with-iteration-checksum/1')):
        if metadata.get(field) != expected or type(metadata.get(field)) is not type(expected):
            raise ValueError(f'invalid metadata {field}')
    if (not isinstance(metadata.get('selected'), str) or
            not re.fullmatch(r'[a-z][a-z0-9_-]{0,63}', metadata['selected'])):
        raise ValueError('invalid metadata selected candidate label')
    if any(type(length) is not int for length in metadata['lengths']):
        raise ValueError('invalid metadata lengths')
    for field in ('baseline_commit', 'candidate_head'):
        if not isinstance(metadata.get(field), str) or not re.fullmatch('[0-9a-f]{40}', metadata[field]):
            raise ValueError(f'invalid metadata {field}')
    for field in ('highway_path', 'zig', 'cxx', 'cpu'):
        if not isinstance(metadata.get(field), str) or not metadata[field].strip():
            raise ValueError(f'invalid metadata {field}')
    if not isinstance(metadata.get('candidate_status'), str):
        raise ValueError('invalid metadata candidate_status')
    cpus, rounds, processes = (metadata.get(k) for k in ('cpus', 'rounds', 'processes'))
    label, hashes = metadata.get('cxx_label'), metadata.get('raw_sha256')
    if (not isinstance(cpus, list) or not cpus or
            any(type(cpu) is not int or cpu < 0 for cpu in cpus) or len(set(cpus)) != len(cpus)):
        raise ValueError('metadata cpus must be unique nonnegative integers')
    if type(rounds) is not int or rounds < 16 or rounds % 16:
        raise ValueError('metadata rounds must be a positive multiple of 16')
    if (metadata.get('round_indices') != list(range(rounds)) or
            any(type(index) is not int for index in metadata['round_indices'])):
        raise ValueError('metadata round_indices must match rounds')
    if type(processes) is not int or processes < 1:
        raise ValueError('metadata processes must be positive')
    if not isinstance(label, str) or not re.fullmatch(r'[A-Za-z0-9_-]+', label):
        raise ValueError('metadata cxx_label must be a nonempty filename label')
    matrix = [{'file': f'{label}-{layout}-cpu{cpu}-p{process}.csv', 'layout': layout,
               'cpu': cpu, 'process': process}
              for process in range(processes) for cpu in cpus for layout in LAYOUTS]
    if (metadata.get('sample_matrix') != matrix or
            any(type(cell['cpu']) is not int or type(cell['process']) is not int
                for cell in metadata['sample_matrix'])):
        raise ValueError('metadata sample_matrix must match CPU/layout/process matrix')
    expected = {cell['file']: (f"{label}-{cell['layout']}", cell['cpu']) for cell in matrix}
    actual = {path.name for path in root.glob('*.csv') if path.is_file()}
    if actual != expected.keys():
        raise ValueError(f'incomplete file matrix: missing={sorted(expected.keys() - actual)}, '
                         f'unexpected={sorted(actual - expected.keys())}')
    if not isinstance(hashes, dict) or hashes.keys() != expected.keys():
        raise ValueError('metadata raw_sha256 must cover exactly the expected file matrix')
    check_identity(root, metadata)
    return rounds, hashes, expected


def summarize(root):
    rounds, hashes, expected = sample_matrix(root)
    processes = defaultdict(list)
    cases = {(kind, pattern, length) for kind in TYPES for pattern in PATTERNS for length in LENGTHS}
    for name, (config, cpu) in sorted(expected.items()):
        path = root / name
        data = checked_hash(path, hashes[name])
        reader = csv.DictReader(io.StringIO(data.decode('utf-8')), strict=True)
        if reader.fieldnames != FIELDS:
            raise ValueError(f'invalid CSV header in {path}')
        rows = defaultdict(list)
        for row in reader:
            if None in row or any(value is None for value in row.values()):
                raise ValueError(f'invalid CSV row width in {path}')
            try:
                length, round_no, iterations = (int(row[k]) for k in ('length', 'round', 'iterations'))
            except ValueError as error:
                raise ValueError(f'invalid sample protocol in {path}: {row}') from error
            if (length < 0 or row['order'] != order(round_no) or
                    iterations != max(16, 131072 // (length + 1))):
                raise ValueError(f'invalid sample protocol in {path}: {row}')
            rows[row['type'], row['pattern'], length].append(row)
        if set(rows) != cases:
            raise ValueError(f'incomplete type/pattern/length matrix in {path}')
        for case, samples in rows.items():
            if [int(v['round']) for v in samples] != list(range(rounds)):
                raise ValueError(f'missing, duplicate or out-of-order rounds in {path}, case {case}; '
                                 f'expected metadata rounds={rounds}')
            values = defaultdict(list)
            for row in samples:
                try:
                    times = {k: float(row[k + '_ns']) for k in KINDS}
                except ValueError as error:
                    raise ValueError(f'invalid sample time in {path}: {row}') from error
                if not all(math.isfinite(t) and t > 0 for t in times.values()):
                    raise ValueError(f'non-finite or non-positive sample time in {path}: {row}')
                values['old_ratio'].append(min(times['old'], times['aa']) / times['new'])
                values['best_ratio'].append(min(times[k] for k in KINDS[3:]) / times['new'])
                values['sat_ratio'].append(min(times[k] for k in ('sat1', 'sat2', 'sat4')) / times['new'])
                values['wide_ratio'].append(min(times[k] for k in ('wide1', 'wide4')) / times['new'])
                values['aa'].append(times['old'] / times['aa'])
                for kind in KINDS[3:]:
                    values[kind + '_ratio'].append(times[kind] / times['new'])
                for kind, value in times.items():
                    values[kind + '_ns'].append(value)
            if not all(math.isfinite(v) and v > 0 for samples in values.values() for v in samples):
                raise ValueError(f'non-finite or non-positive derived ratio in {path}, case {case}')
            processes[config, cpu, *case].append({k: statistics.median(v) for k, v in values.items()})
    cells = {key: {kind: statistics.median(v[kind] for v in values) for kind in values[0]}
             for key, values in processes.items()}
    return len(expected), cells


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('raw', type=pathlib.Path, help='directory of compiler-layout-cpuN-pN.csv samples')
    files, cells = summarize(parser.parse_args(argv).raw)
    print(f'files={files}, conditions={len(cells)}')
    print('Paired per-round medians within process, then median across processes. Ratios >1 favor new Zev.')
    print('old=min(old,aa); best=min(sat1,sat2,sat4,wide1,wide4), selected anew each round.')
    print('Full-scan implementations only; not all possible algorithms. Shared timed checksum overhead included.')
    for config, cpu, kind, pattern in sorted({k[:4] for k in cells}):
        print(f'\n{config} CPU{cpu} {kind} {pattern}')
        for low, high in ((0, 3), (4, 15), (16, 33), (63, 257), (1023, 8193), (65535, 65537)):
            selected = [v for k, v in cells.items() if k[:4] == (config, cpu, kind, pattern) and low <= k[4] <= high]
            for name in ('old_ratio', 'best_ratio', 'sat_ratio', 'wide_ratio'):
                ratios = [v[name] for v in selected]
                geometric = math.exp(statistics.mean(map(math.log, ratios)))
                print(f'{low}..{high} {name}: geometric={geometric:.3f} range={min(ratios):.3f}..{max(ratios):.3f}')
        aa = [v['aa'] for k, v in cells.items() if k[:4] == (config, cpu, kind, pattern)]
        print(f'AA range {min(aa):.3f}..{max(aa):.3f}')
    print('\nAll conditions (absolute times are independently aggregated medians):')
    for key, values in sorted(cells.items()):
        print(key, ' '.join(f'{k}={v:.4f}' for k, v in values.items()))


if __name__ == '__main__':
    main()
