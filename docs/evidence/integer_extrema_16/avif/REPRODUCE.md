# AVIF 16-word replay

The isolated imx and Meridian workers use the original [fixture manifest](../../integer_extrema/avif_inputs.json) and [dependency pins](../../integer_extrema/consumer_revisions.json). The previous Zev module is `0fb2f0475143959a6d58fef6db1f896734c45d8d`. The candidate applies [zev-current.patch](zev-current.patch) to the same commit. The imx patch supplies the original public decoder worker, and the new [Meridian patch](meridian.patch) selects which Zev module handles a contiguous 16-sample `u16` prediction.

Run from the Zev root in Bash. Set `sibling_repos` to the directory containing the dependency Git checkouts.

```sh
zev_repo=$PWD
sibling_repos=/path/to/dependency-checkouts
patches=$zev_repo/docs/evidence/integer_extrema_16/avif
original=$zev_repo/docs/evidence/integer_extrema
consumer_dir=$(mktemp -d)
while IFS=$'\t' read -r repo revision; do
  git -C "$sibling_repos/$repo" worktree add --detach "$consumer_dir/$repo" "$revision" || exit 1
done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' "$original/consumer_revisions.json")
git -C "$zev_repo" worktree add --detach "$consumer_dir/zev" 0fb2f04
git -C "$zev_repo" worktree add --detach "$consumer_dir/zev-previous" 0fb2f04
git -C "$consumer_dir/zev" apply "$patches/zev-current.patch"
git -C "$consumer_dir/imx" apply --unidiff-zero "$original/imx.patch"
git -C "$consumer_dir/meridian" apply --unidiff-zero "$patches/meridian.patch"
for optimization in ReleaseSafe ReleaseFast; do
  (
    cd "$consumer_dir/imx" || exit
    systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
      zig build install-avif-i420-real -j1 -Doptimize="$optimization" \
      -Dcpu=x86_64_v3 -Dexternal-codecs=false --prefix "../$optimization" --summary all
  ) || exit 1
done
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  env PYTHONPATH=tools python3 -B "$patches/avif.py" "$consumer_dir" /tmp/zev-extrema16-avif \
  --skia /path/to/skia --libavif /path/to/libavif --cpu 8 --pairs 21
```

Each optimization level uses one ELF for both modes. `previous` calls the pinned Zev module for the 16-word prediction, and `zev` calls the candidate. Both modes use the candidate for other contiguous lengths and residuals. In ReleaseSafe, `prediction_u16_len16` is a subset of `prediction_u16`. For that subset, the sample count equals 16 times the call count. The previous mode records those calls in `previous_calls`. ReleaseFast compiles out the counters.
