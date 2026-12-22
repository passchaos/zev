# zev API stability policy

`zev` is still pre-1.0, but changes must be explicit and auditable.

## Version source of truth

- `build.zig.zon` owns the package version.
- `zev.version` must match the package version.
- `zig build test` includes `package_test.zig`, which fails if the two versions diverge.

## Compatibility rules before 1.0

- Public API additions are allowed in patch releases when they do not change existing semantics.
- Public API removals, renames, or semantic changes require at least a minor version bump.
- Performance-only implementation changes must keep API behavior and tests stable.
- Benchmark claims must cite the command used, target, input sizes, and gate threshold.

## Zig-style API direction

The goal is not Highway source compatibility. Prefer APIs that are explicit, typed, comptime-friendly, and idiomatic Zig:

- descriptors over macros;
- explicit masks and conversion functions;
- explicit storage types such as `Bf16` when Zig has no native arithmetic lane;
- opt-in dispatch tables and explicit runtime/target feature snapshots rather than hidden global dispatch.

## Release checklist

Before tagging a release:

1. Run `zig build check-release-tag -Drelease-tag=v<version>`.
2. Create a cryptographically signed tag: `git tag -s v<version>`.
3. Run `zig build check-signed-tag -Drelease-tag=v<version>` and confirm `git tag -v` succeeds.
4. Run `zig build publish-gate -Doptimize=ReleaseFast -Drelease-tag=v<version>` and confirm the tag workflow passed its [release evidence matrix](evidence/release_evidence.md).
5. Append a `docs/benchmark-history.md` entry when the benchmark corpus, thresholds, or release baseline changes.
6. Review `docs/highway-feature-matrix.md` and `docs/highway-gap.md` for stale status.

`release-gate` is appropriate for normal CI and branch validation. `publish-gate`
extends it with signed tag verification and should be used for release/tag
automation. On local branches before a signed tag exists, use
`zig build check-signed-tag -Drelease-tag=v<version> -Dsigned-tag-mode=diagnose`
to verify the diagnostic path without accepting an unsigned release.

GitHub Actions tag builds import the `RELEASE_SIGNING_PUBLIC_KEY` repository
variable before running `git tag -v`; keep that variable synchronized with the
trusted release signing key.
