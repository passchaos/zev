import collections
import csv
import hashlib
import json
from pathlib import Path
import statistics
import sys

probe = Path(__file__).resolve().parent
repo = probe.parents[1]
sys.path.insert(0, str(repo / 'tools'))
from comparison.stats import paired

samples = collections.defaultdict(lambda: collections.defaultdict(list))
checksums = collections.defaultdict(set)
expected_modes = ['baseline', 'selects', 'candidate', 'highway']
passes = sorted(probe.glob('cpu6-pass*.csv'))
assert len(passes) == 3
for path in passes:
    with path.open() as handle:
        rows = list(csv.DictReader(handle))
    assert len(rows) == 960
    history = collections.defaultdict(list)
    for row in rows:
        blocks, offset, rd, position, iterations, ns = (int(row[x]) for x in ('blocks', 'offset', 'round', 'position', 'iterations', 'ns'))
        mode = row['mode']
        expected = (rd + 4 + (3 - position if rd & 1 else position)) % 4
        assert mode == expected_modes[expected]
        assert iterations * blocks == 1 << 19 and ns > 0
        assert row['input_hash'] == row['output_hash']
        checksums[blocks, offset].add(row['output_hash'])
        history[blocks, offset, mode].append(rd)
        samples[blocks, offset][mode].append(ns / iterations / blocks)
    assert len(history) == 40 and all(rds == list(range(24)) for rds in history.values())

result = {
    'baseline': '9bd143c',
    'highway': 'cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66',
    'cpu': 6,
    'warmups_per_process': 4,
    'measured_pairs_per_row': 72,
    'samples': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in passes},
    'whole_process_peak_rss': [p.read_text().strip() for p in sorted(probe.glob('peak-rss-pass*.txt'))],
    'rows': [],
}
for (blocks, offset), modes in sorted(samples.items()):
    assert len(checksums[blocks, offset]) == 1
    medians = {m: statistics.median(v) for m, v in modes.items()}
    comparisons = {m + '/candidate': paired(modes[m], modes['candidate']) for m in expected_modes if m != 'candidate'}
    print(f"{blocks:4} blocks offset {offset} " + ', '.join(f'{m} {medians[m]:.3f} ns/block' for m in expected_modes))
    print('  ' + ', '.join(f"{m} {s['median_speedup']:.3f}× CI {s['ci95'][0]:.3f}–{s['ci95'][1]:.3f}" for m, s in comparisons.items()))
    result['rows'].append({'blocks': blocks, 'element_offset': offset, 'checksum': next(iter(checksums[blocks, offset])), 'median_ns_per_block': medians, 'paired': comparisons})
(probe / 'summary.json').write_text(json.dumps(result, indent=2) + '\n')
