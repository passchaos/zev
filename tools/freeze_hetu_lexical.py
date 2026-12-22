"""Freeze public Clef-Flash output rows and Hetu's prepared option spans."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import urllib.request


HETU = "949cc32baf7768f35dd3843fbb4dca068ddcf122"
MODEL = "fb4417d31c1d0f9e7e77f1141b40aaede7491e00"
ORACLE = "src/runtime/decision/clef/testdata/prepare_oracle.json"
SHARD = "model-00001-of-00004.safetensors"
SHARD_SIZE = 4_942_706_120
SHARD_LFS_SHA256 = "8b45a8e968141cdcc58fb71c9adfc258e2c77b5f062bc636c1fd5bc5d916b565"
BASE = f"https://huggingface.co/Cloudflare/clef-flash/resolve/{MODEL}"
WIDTH = 4096
VOCAB = 248320
MAGIC = b"zev.lex-bank/1\0\0"
REQUESTS = {"training": ("choice_noul_score", "fallback_and_overrides"),
            "validation": ("unicode_and_special_tokens", "json_number_rendering")}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read_range(start, size):
    end = start + size - 1
    # Include the range in the URL as well, so intermediary caches cannot
    # return a response for a different Range header.
    request = urllib.request.Request(f"{BASE}/{SHARD}?download=true&zev_range={start}-{end}",
                                     headers={"Range": f"bytes={start}-{end}", "Accept-Encoding": "identity"})
    with urllib.request.urlopen(request, timeout=40) as response:
        if response.status != 206 or response.headers.get("Content-Range") != f"bytes {start}-{end}/{SHARD_SIZE}":
            raise ValueError("server did not return the pinned safetensors range")
        data = response.read(size + 1)
    if len(data) != size:
        raise ValueError("truncated model slice")
    return data


def mean(rows, tokens):
    """Independent ordered f64 sum, rounded via f32 to BF16."""
    values = [struct.unpack(f"<{WIDTH}H", rows[token]) for token in tokens]
    result = bytearray()
    for column in zip(*values):
        total = 0.0
        for value in column:
            total += struct.unpack("<f", struct.pack("<I", value << 16))[0]
        bits, = struct.unpack("<I", struct.pack("<f", total / len(tokens)))
        result.extend(struct.pack("<H", ((bits + 0x7fff + ((bits >> 16) & 1)) >> 16) & 0xffff))
    return bytes(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hetu", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.output.exists() and any(args.output.iterdir()):
        parser.error("choose an empty output directory")
    recorded = subprocess.check_output(["git", "-C", str(args.hetu), "show", f"{HETU}:{ORACLE}"])
    oracle = json.loads(recorded)
    prepared = {case["request"]["id"]: [case["input_ids"][span["start"]:span["end"]]
                for question in case["questions"] for span in question["option_spans"]] for case in oracle["cases"]}
    ids = sorted({token for requests in REQUESTS.values() for request in requests for tokens in prepared[request] for token in tokens})
    if not ids or not 0 <= ids[0] <= ids[-1] < VOCAB:
        raise ValueError("token IDs do not fit model vocabulary")
    header_size, = struct.unpack("<Q", read_range(0, 8))
    if not 0 < header_size < 1 << 20:
        raise ValueError("unexpected safetensors header size")
    header = read_range(8, header_size)
    head = json.loads(header)["lm_head.weight"]
    start, end = head["data_offsets"]
    if (head["dtype"], head["shape"], end - start) != ("BF16", [VOCAB, WIDTH], VOCAB * WIDTH * 2):
        raise ValueError("output embeddings no longer match Hetu's checkpoint ABI")
    base = 8 + header_size + start
    if base + VOCAB * WIDTH * 2 > SHARD_SIZE:
        raise ValueError("output embeddings exceed the shard")
    with ThreadPoolExecutor(max_workers=6) as pool:
        data = list(pool.map(lambda token: read_range(base + token * WIDTH * 2, WIDTH * 2), ids))
    rows = dict(zip(ids, data))
    args.output.mkdir(parents=True, exist_ok=True)
    for split, requests in REQUESTS.items():
        calls = [(request, index, tokens) for request in requests for index, tokens in enumerate(prepared[request])]
        selected = sorted({token for _, _, tokens in calls for token in tokens})
        bank = bytearray(MAGIC + struct.pack("<IIIII", WIDTH, VOCAB, len(selected), len(calls), base))
        for token in selected:
            bank.extend(struct.pack("<I", token) + rows[token])
        manifest = []
        for request, option, tokens in calls:
            if not tokens:
                raise ValueError("empty option token span")
            output = mean(rows, tokens)
            bank.extend(struct.pack(f"<{1 + len(tokens)}I", len(tokens), *tokens) + output)
            manifest.append({"request": request, "option": option, "tokens": tokens, "output_sha256": sha(output)})
        compressed = gzip.compress(bytes(bank), mtime=0)
        (args.output / f"{split}.bin.gz").write_bytes(compressed)
        (args.output / f"{split}.json").write_text(json.dumps({"schema": "zev.hetu-lexical-corpus/1", "split": split,
            "hetu_commit": HETU, "prepare_oracle_sha256": sha(recorded), "model": "Cloudflare/clef-flash", "model_commit": MODEL,
            "shard": SHARD, "shard_lfs_sha256": SHARD_LFS_SHA256, "header_sha256": sha(header), "shape": [VOCAB, WIDTH],
            "tensor_file_offset": base, "sha256": sha(bank), "compressed_sha256": sha(compressed),
            "rows": [{"token": token, "sha256": sha(rows[token])} for token in selected], "calls": manifest}, indent=2) + "\n")
        print(split, len(calls), "options", len(selected), "rows", flush=True)
    license_url = f"{BASE}/LICENSE"
    with urllib.request.urlopen(license_url, timeout=20) as source:
        (args.output / "MODEL-LICENSE.txt").write_bytes(source.read().replace(b"\r\n", b"\n"))


if __name__ == "__main__":
    main()
