# AVX2 byte expand machine code

Zig 0.16.0 linked these `ReleaseFast` ELFs for `x86_64-linux-gnu` and `x86_64_v3` using LLVM. Disassembly uses Ubuntu LLVM version 21.1.8.

Each symbol calls the public `Block.expand` (register) or `Block.expandLoad` (exact) entry. The precomputed-mask driver passes mask bits. The predicate driver forms a mask with `Block.gt` and times `u8` after validating both `u8` and `i8`.

DWARF source paths identify the previous and current implementations. Counts list previous / current. Logical widths are in byte lanes. ELF symbol sizes exclude alignment padding.

The audit checks the ModR/M byte of each `VINSERTI128` in the current 32-lane exact symbols.

The full listings give symbol names, source locations and instruction bytes. [avx2-codegen.asm.gz](avx2-codegen.asm.gz)

To regenerate, pass the build directories containing `expand-compare` and `build.json`.

```sh
python3 docs/evidence/expand_load/avx2-codegen.py \
  --objdump llvm-objdump-21 \
  --expand FINAL/clang-build FINAL/gcc-build \
  --predicate PREDICATE_FINAL/clang-build PREDICATE_FINAL/gcc-build \
  --predicate-smoke PREDICATE_FINAL/clang-smoke/summary.json \
  --predicate-measured PREDICATE_FINAL/clang-measured/summary.json PREDICATE_FINAL/gcc-measured/summary.json \
  --report docs/evidence/expand_load/avx2-codegen.md \
  --disassembly docs/evidence/expand_load/avx2-codegen.asm.gz
```

## Precomputed mask (clang++-21)

- ELF SHA-256 `3a46ff2802b9932e37a4e99b55f6f8da13c2093aab3e14b59a64f1f72f6188a5`
- Build manifest SHA-256 `77697e8f58baa56f10c0ae03d14c99b4f5425ab169515bf5d3a8ae1e22678981`
- Previous Zev commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- Current Zev base commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- `driver/kernels.zig` SHA-256 `15923afdd011cfb068a8be5278d4c0a4857a728118b3870bc28f8d2c59ec975c`
- Current `ops/expand_x86.zig` SHA-256 `98e5138e773d8200e21cf543c5cc613878385f93b78c0e0d4ba36ab0893bb1df`
- Current 32-lane exact `VINSERTI128` sources (`u8` with 3 XMM and 0 m128)

| Element | Lanes | API | Bytes | Instructions | VPSHUFB | Vector compares | MOVMSK | POPCNT |
| --- | ---: | --- | ---: | ---: | --- | --- | --- | ---: |
| u8 | 8 | exact | 364 / 174 | 113 / 50 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×2 / 0 | vmovmskps ymm ×1 / 0 | 0 / 1 |
| u8 | 8 | register | 397 / 52 | 121 / 14 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×2 / 0 | vmovmskps ymm ×1 / 0 | 0 / 0 |
| u8 | 16 | exact | 1036 / 250 | 266 / 65 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×4 / 0 | vpmovmskb xmm ×1 / 0 | 0 / 2 |
| u8 | 16 | register | 1032 / 121 | 263 / 33 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×4 / 0 | vpmovmskb xmm ×1 / 0 | 0 / 1 |
| u8 | 32 | exact | 2291 / 410 | 532 / 113 | 0 / vpshufb ymm ×1 | vpcmpeqq ymm ×7 / 0 | 0 / 0 | 0 / 4 |
| u8 | 32 | register | 2584 / 232 | 550 / 60 | 0 / vpshufb ymm ×2 | vpcmpeqq ymm ×7 / 0 | 0 / 0 | 0 / 3 |

## Precomputed mask (g++)

- ELF SHA-256 `b1e4e673d4c7bfc464acbc6c075c27550bdf655ea86d9059bbdfb04f7763d9ac`
- Build manifest SHA-256 `dc199227ce72f76482604fdfe99a41b4f6cb963af8aaca7f527d188a207d4813`
- Previous Zev commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- Current Zev base commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- `driver/kernels.zig` SHA-256 `15923afdd011cfb068a8be5278d4c0a4857a728118b3870bc28f8d2c59ec975c`
- Current `ops/expand_x86.zig` SHA-256 `98e5138e773d8200e21cf543c5cc613878385f93b78c0e0d4ba36ab0893bb1df`
- Current 32-lane exact `VINSERTI128` sources (`u8` with 3 XMM and 0 m128)

| Element | Lanes | API | Bytes | Instructions | VPSHUFB | Vector compares | MOVMSK | POPCNT |
| --- | ---: | --- | ---: | ---: | --- | --- | --- | ---: |
| u8 | 8 | exact | 364 / 174 | 113 / 50 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×2 / 0 | vmovmskps ymm ×1 / 0 | 0 / 1 |
| u8 | 8 | register | 397 / 52 | 121 / 14 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×2 / 0 | vmovmskps ymm ×1 / 0 | 0 / 0 |
| u8 | 16 | exact | 1036 / 250 | 266 / 65 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×4 / 0 | vpmovmskb xmm ×1 / 0 | 0 / 2 |
| u8 | 16 | register | 1032 / 121 | 263 / 33 | 0 / vpshufb xmm ×1 | vpcmpeqq ymm ×4 / 0 | vpmovmskb xmm ×1 / 0 | 0 / 1 |
| u8 | 32 | exact | 2291 / 410 | 532 / 113 | 0 / vpshufb ymm ×1 | vpcmpeqq ymm ×7 / 0 | 0 / 0 | 0 / 4 |
| u8 | 32 | register | 2584 / 232 | 550 / 60 | 0 / vpshufb ymm ×2 | vpcmpeqq ymm ×7 / 0 | 0 / 0 | 0 / 3 |

## Predicate (clang++-21)

- ELF SHA-256 `8180bb32e895dbea177fd23316c6b09b1aa9d492bd67a43cc8f2e8596354ce14`
- Build manifest SHA-256 `a1a383880707c560a734b9572efccee349627600cf4554de3267ab700c509e8b`
- Previous Zev commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- Current Zev base commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- `driver/kernels.zig` SHA-256 `5d3f9d469ef3027886b9c7d993597f6a020b87cc446aee4845a04cb08b6df5c4`
- Current `ops/expand_x86.zig` SHA-256 `98e5138e773d8200e21cf543c5cc613878385f93b78c0e0d4ba36ab0893bb1df`
- Measured summary SHA-256 `7295414548214727cb45ce9958bf8671dca5c92b1c297e147e7b6d44c4a7d212`
- Six-condition smoke summary SHA-256 `64f201e7935d9864059db91cbe4e46d945da50718d4f5c0de22b6afe7ce0c45d`
- Current 32-lane exact `VINSERTI128` sources (`i8` with 3 XMM and 0 m128, `u8` with 3 XMM and 0 m128)

| Element | Lanes | API | Bytes | Instructions | VPSHUFB | Vector compares | MOVMSK | POPCNT |
| --- | ---: | --- | ---: | ---: | --- | --- | --- | ---: |
| i8 | 8 | exact | 329 / 180 | 106 / 52 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| i8 | 8 | register | 359 / 74 | 114 / 19 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 0 |
| i8 | 16 | exact | 949 / 240 | 248 / 68 | 0 / vpshufb xmm ×1 | vpcmpgtb xmm ×1 / vpcmpgtb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 2 |
| i8 | 16 | register | 927 / 127 | 240 / 34 | 0 / vpshufb xmm ×1 | vpcmpgtb xmm ×1 / vpcmpgtb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| i8 | 32 | exact | 2119 / 421 | 532 / 117 | 0 / vpshufb ymm ×1 | vpcmpgtb ymm ×1 / vpcmpgtb ymm ×1, vpcmpgtb xmm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1, vpmovmskb xmm ×1 | 0 / 4 |
| i8 | 32 | register | 2344 / 243 | 543 / 62 | 0 / vpshufb ymm ×2 | vpcmpgtb ymm ×1 / vpcmpgtb ymm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1 | 0 / 3 |
| u8 | 8 | exact | 329 / 180 | 106 / 52 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| u8 | 8 | register | 359 / 74 | 114 / 19 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 0 |
| u8 | 16 | exact | 940 / 247 | 245 / 69 | 0 / vpshufb xmm ×1 | vpcmpeqb xmm ×1 / vpcmpeqb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 2 |
| u8 | 16 | register | 936 / 141 | 242 / 37 | 0 / vpshufb xmm ×1 | vpcmpeqb xmm ×1 / vpcmpeqb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| u8 | 32 | exact | 1766 / 431 | 440 / 120 | 0 / vpshufb ymm ×1 | vpcmpeqb ymm ×1 / vpcmpeqb ymm ×1, vpcmpeqb xmm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1, vpmovmskb xmm ×1 | 0 / 4 |
| u8 | 32 | register | 1978 / 256 | 453 / 64 | 0 / vpshufb ymm ×2 | vpcmpeqb ymm ×1 / vpcmpeqb ymm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1 | 0 / 3 |

## Predicate (g++)

- ELF SHA-256 `23092ce95d33e2402f335a29607460553f00b25cb4b2c05b6da861699b34711a`
- Build manifest SHA-256 `eebc39a1a673dfd1639181a460a5bda8b8f03b2f034ccdf7fe9b0419cd5ff282`
- Previous Zev commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- Current Zev base commit `49a09c1eab0e1a770d9585385e57b659bed92076`
- `driver/kernels.zig` SHA-256 `5d3f9d469ef3027886b9c7d993597f6a020b87cc446aee4845a04cb08b6df5c4`
- Current `ops/expand_x86.zig` SHA-256 `98e5138e773d8200e21cf543c5cc613878385f93b78c0e0d4ba36ab0893bb1df`
- Measured summary SHA-256 `9486db46184963e9b20a33295f9e557fd114d1e1dd2154387238861b5639daa7`
- Current 32-lane exact `VINSERTI128` sources (`i8` with 3 XMM and 0 m128, `u8` with 3 XMM and 0 m128)

| Element | Lanes | API | Bytes | Instructions | VPSHUFB | Vector compares | MOVMSK | POPCNT |
| --- | ---: | --- | ---: | ---: | --- | --- | --- | ---: |
| i8 | 8 | exact | 329 / 180 | 106 / 52 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| i8 | 8 | register | 359 / 74 | 114 / 19 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 0 |
| i8 | 16 | exact | 949 / 240 | 248 / 68 | 0 / vpshufb xmm ×1 | vpcmpgtb xmm ×1 / vpcmpgtb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 2 |
| i8 | 16 | register | 927 / 127 | 240 / 34 | 0 / vpshufb xmm ×1 | vpcmpgtb xmm ×1 / vpcmpgtb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| i8 | 32 | exact | 2119 / 421 | 532 / 117 | 0 / vpshufb ymm ×1 | vpcmpgtb ymm ×1 / vpcmpgtb ymm ×1, vpcmpgtb xmm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1, vpmovmskb xmm ×1 | 0 / 4 |
| i8 | 32 | register | 2344 / 243 | 543 / 62 | 0 / vpshufb ymm ×2 | vpcmpgtb ymm ×1 / vpcmpgtb ymm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1 | 0 / 3 |
| u8 | 8 | exact | 329 / 180 | 106 / 52 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| u8 | 8 | register | 359 / 74 | 114 / 19 | 0 / vpshufb xmm ×1 | vpcmpgtw xmm ×1 / vpcmpgtw xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 0 |
| u8 | 16 | exact | 940 / 247 | 245 / 69 | 0 / vpshufb xmm ×1 | vpcmpeqb xmm ×1 / vpcmpeqb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 2 |
| u8 | 16 | register | 936 / 141 | 242 / 37 | 0 / vpshufb xmm ×1 | vpcmpeqb xmm ×1 / vpcmpeqb xmm ×1 | vpmovmskb xmm ×1 / vpmovmskb xmm ×1 | 0 / 1 |
| u8 | 32 | exact | 1766 / 431 | 440 / 120 | 0 / vpshufb ymm ×1 | vpcmpeqb ymm ×1 / vpcmpeqb ymm ×1, vpcmpeqb xmm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1, vpmovmskb xmm ×1 | 0 / 4 |
| u8 | 32 | register | 1978 / 256 | 453 / 64 | 0 / vpshufb ymm ×2 | vpcmpeqb ymm ×1 / vpcmpeqb ymm ×1 | vpmovmskb ymm ×1 / vpmovmskb ymm ×1 | 0 / 3 |
