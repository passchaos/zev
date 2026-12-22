#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

exe=${1:-out/ReleaseSafe-x86_64_v3/bin/jpeg-rgb-consumer}
sha256sum --check fixtures.sha256
output_dir=$(mktemp -d "$PWD/encode.XXXXXXXX")
for photo in cat portrait_2; do
    for sampling in s444 s422 s420; do
        prefix="$output_dir/$photo-$sampling"
        "$exe" encode previous "$sampling" "fixtures/$photo.jpg" "$prefix-previous.jpg" |
            tee -a "$output_dir/audit.jsonl"
        "$exe" encode current "$sampling" "fixtures/$photo.jpg" "$prefix-current.jpg" |
            tee -a "$output_dir/audit.jsonl"
        cmp "$prefix-previous.jpg" "$prefix-current.jpg"
    done
done
sha256sum "$exe" > "$output_dir/executable.sha256"
printf 'Six JPEG pairs agree byte for byte. Audit logs and JPEGs are in %s.\n' "$output_dir"
