#!/usr/bin/env python3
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
KINDS = ('old', 'old_aa', 'new', 'hwy1', 'hwy2', 'hwy4')


def sample_matrix(root):
    metadata_path = root.parent / 'metadata.json'
    try:
        metadata = json.loads(metadata_path.read_text())
    except (OSError, ValueError) as error:
        raise ValueError(f"cannot read metadata: {metadata_path}") from error
    if not isinstance(metadata, dict):
        raise ValueError("metadata must be an object")
    cpus = metadata.get('cpus')
    rounds = metadata.get('rounds')
    processes = metadata.get('processes')
    label = metadata.get('cxx_label')
    hashes = metadata.get('raw_sha256')
    if (not isinstance(cpus, list) or not cpus or
            any(type(cpu) is not int or cpu < 0 for cpu in cpus) or len(set(cpus)) != len(cpus)):
        raise ValueError("metadata cpus must be unique nonnegative integers")
    if type(rounds) is not int or rounds < 12 or rounds % 12:
        raise ValueError("metadata rounds must be a positive multiple of 12")
    if type(processes) is not int or processes < 1:
        raise ValueError("metadata processes must be positive")
    if not isinstance(label, str) or not re.fullmatch(r'[A-Za-z0-9_-]+', label):
        raise ValueError("metadata cxx_label must be a nonempty filename label")
    expected = {f'{label}-{layout}-cpu{cpu}-p{process}.csv': (f'{label}-{layout}', cpu)
                for layout in ('primary', 'reversed') for cpu in cpus for process in range(processes)}
    actual = {path.name for path in root.glob('*.csv') if path.is_file()}
    if actual != expected.keys():
        raise ValueError(f"incomplete file matrix: missing={sorted(expected.keys() - actual)}, "
                         f"unexpected={sorted(actual - expected.keys())}")
    if not isinstance(hashes, dict) or hashes.keys() != expected.keys():
        raise ValueError("metadata raw_sha256 must cover exactly the expected file matrix")
    return rounds, hashes, expected


def summarize(root):
    rounds, hashes, expected = sample_matrix(root)
    processes = defaultdict(list)
    for name, (config, cpu) in sorted(expected.items()):
        path = root / name
        data = path.read_bytes()
        if hashlib.sha256(data).hexdigest() != hashes[name]:
            raise ValueError(f"raw SHA-256 mismatch in {path}")
        rows = defaultdict(list)
        for row in csv.DictReader(io.StringIO(data.decode('utf-8'))):
            length = int(row['length'])
            round_no = int(row['round'])
            rotation = (round_no // 2) % 6
            order = ''.join(str((rotation + (5 - i if round_no % 2 else i)) % 6) for i in range(6))
            if (int(row['offset']) != 1 or row['order'] != order or
                    int(row['iterations']) != max(16, 131072 // (length + 1))):
                raise ValueError(f"invalid sample protocol in {path}: {row}")
            rows[length].append(row)
        if set(rows) != LENGTHS:
            raise ValueError(f"incomplete length matrix in {path}")
        for length, samples in rows.items():
            if [int(v['round']) for v in samples] != list(range(rounds)):
                raise ValueError(f"missing or duplicate rounds in {path}, length {length}; "
                                 f"expected metadata rounds={rounds}")
            values = defaultdict(list)
            for row in samples:
                times = {k: float(row[k + '_ns']) for k in KINDS}
                if not all(math.isfinite(t) and t > 0 for t in times.values()):
                    raise ValueError(f"non-finite or non-positive sample time in {path}: {row}")
                values['old_ratio'].append(min(times['old'], times['old_aa']) / times['new'])
                values['best_ratio'].append(min(times['hwy1'], times['hwy2'], times['hwy4']) / times['new'])
                values['aa'].append(times['old'] / times['old_aa'])
                for kind in ('hwy1', 'hwy2', 'hwy4'):
                    values[kind + '_ratio'].append(times[kind] / times['new'])
                for kind, value in times.items():
                    values[kind + '_ns'].append(value)
            processes[config, cpu, length].append({k: statistics.median(v) for k, v in values.items()})
    cells = {key: {kind: statistics.median(v[kind] for v in values) for kind in values[0]}
             for key, values in processes.items()}
    return len(expected), cells


def main(argv=None):
    parser = argparse.ArgumentParser(description="Summarize balanced same-ELF u64 wrapping comparisons")
    parser.add_argument("raw", type=pathlib.Path, help="directory of compiler-layout-cpuN-pN.csv samples")
    files, cells = summarize(parser.parse_args(argv).raw)
    print(f'files={files}, conditions={len(cells)}')
    print('Paired per-round medians within process, then median across processes. Ratios >1 favor new Zev.')
    print('old uses min(A,A); best Highway uses the minimum of the three Highway times each round.')
    for config, cpu in sorted({k[:2] for k in cells}):
        print(f'\n{config} CPU{cpu}')
        for low, high in ((0, 3), (4, 15), (16, 33), (63, 257), (1023, 8193), (65535, 65537)):
            selected = [v for k, v in cells.items() if k[:2] == (config, cpu) and low <= k[2] <= high]
            for name in ('old_ratio', 'best_ratio'):
                ratios = [v[name] for v in selected]
                geometric = math.exp(statistics.mean(map(math.log, ratios)))
                print(f'{low}..{high} {name}: geometric={geometric:.3f} range={min(ratios):.3f}..{max(ratios):.3f}')
        aa = [v['aa'] for k, v in cells.items() if k[:2] == (config, cpu)]
        print(f'AA range {min(aa):.3f}..{max(aa):.3f}')
    print('\nAll conditions (absolute times are independently aggregated medians):')
    for key, values in sorted(cells.items()):
        print(key, ' '.join(f'{k}={v:.4f}' for k, v in values.items()))


if __name__ == '__main__':
    main()
