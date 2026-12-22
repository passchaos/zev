#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
base_dir=$(pwd -P)

optimize=${1:-ReleaseSafe}
cpu_model=${2:-x86_64_v3}
case "$optimize" in
    ReleaseSafe|ReleaseFast) ;;
    *) printf 'Expected ReleaseSafe or ReleaseFast.\n' >&2; exit 2 ;;
esac
case "$cpu_model" in
    *[![:alnum:]_+.-]*) printf 'Invalid CPU model.\n' >&2; exit 2 ;;
esac
test "$(git -C imx rev-parse HEAD)" = b309b223f662b1f457efdaa668dbc69ecb402098
while read -r package revision; do
    if [[ $package == zev ]]; then continue; fi
    test "$(git -C "$package" rev-parse HEAD)" = "$revision"
    test -z "$(git -C "$package" status --porcelain=v1 --untracked-files=no)"
done < frozen-dependencies.txt

output_dir="$base_dir/out/$optimize-$cpu_model"
mkdir -p -- "$output_dir"
{
    git -C imx log -1 --format='imx %H'
    git -C zev log -1 --format='zev %H'
    git -C zev status --short
    zig version
    printf '%s\n' "$optimize $cpu_model"
} > "$output_dir/sources.txt"

cd imx
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
    zig build jpeg-rgb-consumer "-Doptimize=$optimize" "-Dcpu=$cpu_model" -j1 --summary all \
    --global-cache-dir "$base_dir/.zig-global-cache" --prefix "$output_dir" \
    2>&1 | tee "$output_dir/build.log"
