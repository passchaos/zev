#!/usr/bin/env python3
"""Freeze short ICUZ display names as a portable zev.lines/1 input."""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import struct
import subprocess


ICUZ_REVISION = "09300211036cb174a192e0ce7e43d24d5798b67a"
DATA = "src/unicode/format/display_names_data.bin"
LICENSE = "licenses/Unicode-3.0.txt"
PINNED_SHA256 = {
    DATA: "3b15f7c0e37fe7c7e0c460a5dfaefb4b8f251ece650c25ab83b01242848b0c77",
    "src/unicode/format/display_names.zig": "12cbf5aec4fc2331ece5d75b1da233547a4376532c700f8f4035c4f1644c893c",
    "tools/unicode/format/generate_display_names.py": "c210c918afff71c929ddcc2e0da812510cebf4dfb0388abdddda856108b60203",
    "tools/unicode/verify_committed.py": "8f180c57b922ca04a2c10996293c08120f8fca22629453b7e7a6d4c4ef3d68d4",
    LICENSE: "e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96",
}
MAPS = (
    "language_long", "language_short", "language_variant",
    "script_long", "script_short", "region_long", "region_short",
    "variant_long", "variant_short", "calendar", "field_long", "field_short", "field_narrow",
)
MAX_BYTES = 31
BANK_NAME = "icuz-display-short"
BANK_MAGIC = b"zev.lines/1".ljust(16, b"\0")
HEADER = struct.Struct("<4sB3xHHIII")
LOCALE = struct.Struct("<IBB" + "IH" * len(MAPS) + "III")
ENTRY = struct.Struct("<II")
U64 = struct.Struct("<Q")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def pinned_source(repo, name):
    data = subprocess.check_output(
        ["git", "-C", repo, "show", f"{ICUZ_REVISION}:{name}"],
    )
    if sha(data) != PINNED_SHA256[name]:
        raise ValueError(f"ICUZ source digest differs for {name}")
    return data


def short_rows(data):
    magic, version, locale_count, _, entry_count, string_size, _ = HEADER.unpack_from(data)
    if (magic, version) != (b"CJLD", 2):
        raise ValueError("expected ICUZ CJLD v2 display name data")
    entry_base = HEADER.size + LOCALE.size * locale_count
    string_base = entry_base + ENTRY.size * entry_count
    if string_base + string_size != len(data):
        raise ValueError("display name data lengths differ")
    pool = data[string_base:]

    def string_at(offset):
        end = pool.find(b"\0", offset)
        if end < 0:
            raise ValueError("display name string offset or terminator is invalid")
        return pool[offset:end]

    rows = {}
    qualifying = Counter()
    first_source = Counter()
    locales = set()
    cursor = 0
    for index in range(locale_count):
        id_offset, id_size, _, *fields = LOCALE.unpack_from(data, HEADER.size + index * LOCALE.size)
        locale = string_at(id_offset).decode("ascii")
        if len(locale) != id_size or locale in locales:
            raise ValueError("invalid locale record")
        locales.add(locale)
        for map_index, name in enumerate(MAPS):
            start, count = fields[2 * map_index:2 * map_index + 2]
            if start != cursor or start + count > entry_count:
                raise ValueError("display name entry spans differ")
            cursor += count
            for entry in range(start, cursor):
                _, value_offset = ENTRY.unpack_from(data, entry_base + entry * ENTRY.size)
                value = string_at(value_offset)
                if not 1 <= len(value) <= MAX_BYTES:
                    continue
                qualifying[name] += 1
                if value not in rows:
                    rows[value] = value.decode("utf-8")
                    first_source[name] += 1
    if cursor != entry_count or not rows:
        raise ValueError("display name entries were not covered")
    return rows, {
        "source_locales": locale_count,
        "source_references": entry_count,
        "eligible_references": sum(qualifying.values()),
        "eligible_references_by_map": dict(qualifying),
        "first_unique_values_by_map": dict(first_source),
    }


def compare_bank(path, rows):
    bank = path.read_bytes()
    if len(bank) < 24 or bank[:16] != BANK_MAGIC:
        raise ValueError(f"invalid line-bank header in {path}")
    count, = U64.unpack_from(bank, 16)
    position = 24
    overlap = set()
    for _ in range(count):
        length, = U64.unpack_from(bank, position)
        position += 8
        end = position + length
        if end > len(bank):
            raise ValueError(f"truncated prior bank {path}")
        value = bank[position:end]
        if value in rows:
            overlap.add(value)
        position = end
    if position != len(bank):
        raise ValueError(f"unexpected trailing bytes in {path}")
    if overlap:
        raise ValueError(f"{path} shares {len(overlap)} unique records")
    return {"bank": path.name, "sha256": sha(bank), "calls": count, "exact_unique_overlap": 0}


def generate(icuz, output, prior_banks):
    source = {name: pinned_source(icuz, name) for name in PINNED_SHA256}
    rows, table = short_rows(source[DATA])
    compared = [compare_bank(path, rows) for path in prior_banks]
    synthetic = bytes((i * 73 + 11) & 0xff for i in range(MAX_BYTES))
    if any(synthetic[:length] in rows for length in range(MAX_BYTES + 1)):
        raise ValueError("the previously used synthetic length cases overlap this bank")

    blob = BANK_MAGIC + U64.pack(len(rows)) + b"".join(U64.pack(len(row)) + row for row in rows)
    byte_counts = Counter(byte for row in rows for byte in row)
    ascii_records = sum(row.isascii() for row in rows)
    expected = sum(map(len, rows.values()))
    start_bytes = sum(count for byte, count in byte_counts.items() if byte & 0xc0 != 0x80)
    if start_bytes != expected:
        raise ValueError("UTF-8 decoded length disagrees with the count predicate")
    manifest = {
        "schema": "zev.line-corpus/1",
        "name": BANK_NAME,
        "bank": f"{BANK_NAME}.bank",
        "sha256": sha(blob),
        "calls": len(rows),
        "bytes": sum(byte_counts.values()),
        "expected_starts": expected,
        "length_distribution": dict(sorted(Counter(map(len, rows)).items())),
        "ascii_records": ascii_records,
        "non_ascii_records": len(rows) - ascii_records,
        "continuation_bytes": sum(byte_counts.values()) - start_bytes,
        "source": {
            "icuz_commit": ICUZ_REVISION,
            "cldr_archive_named_by_icuz_generator": "cldr-common-48.zip",
            "sha256": PINNED_SHA256,
            "table": table,
        },
        "selection": {
            "bytes_per_record": [1, MAX_BYTES],
            "record": "unaltered UTF-8 display-name value bytes",
            "order": "ICUZ locale and map directory order, then first exact value occurrence",
            "duplicates_removed": table["eligible_references"] - len(rows),
        },
        "novelty_checks": {
            "compared_banks": compared,
            "synthetic_length_cases": {"lengths": [0, MAX_BYTES], "exact_unique_overlap": 0},
        },
        "scope": "ICUZ display-table labels replayed individually for non-continuation byte counting",
    }
    output.mkdir(parents=True, exist_ok=True)
    paths = [output / f"{BANK_NAME}.bank", output / f"{BANK_NAME}.json", output / Path(LICENSE).name]
    if any(path.exists() for path in paths):
        raise FileExistsError("choose an output directory without the bank, manifest or license")
    paths[0].write_bytes(blob)
    paths[1].write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    paths[2].write_bytes(source[LICENSE])
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--icuz", required=True, type=Path, help="local Git repository containing the pinned ICUZ commit")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--compare-bank", action="append", default=[], type=Path, help="prior bank to check for exact overlap")
    args = parser.parse_args()
    result = generate(args.icuz, args.output, args.compare_bank)
    print(f"{result['calls']} records, {result['bytes']} bytes, {result['expected_starts']} starts, SHA-256 {result['sha256']}")


if __name__ == "__main__":
    main()
