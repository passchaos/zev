# x86-64 `x86_64_v2` 与 `baseline` (SSE2) 全 10 类型 128 位 `z.countIf` 优化证据

## 1. 背景与根因诊断

对 `c819d4d` 在 `-mcpu=x86_64_v2`（SSSE3 + SSE4.2 + POPCNT）与 `-mcpu=baseline`（SSE2，无 POPCNT）下导出 `z.countIf` 的反汇编分析发现：
1. **`u8 / i8` 在 `x86_64_v2` 与 `baseline` 下的回退（`src/ops/count_x86.zig`）**：
   - 原 `count_x86.supported(T, lanes)` 硬编码 `lanes == 32`（仅 AVX2 生效）。
   - 在 `x86_64_v2` 与 `baseline`（`lanes == 16`）下，`z.countIf(u8/i8)` 退化为 `src/algorithms.zig` 的单向量循环：在 `x86_64_v2` 上每 16B 执行 `pmovmskb + xorl $0xffff + popcntl + addq`，在 `baseline` 上每 16B 执行 **14 条指令的通用寄存器 SWAR 人口计数**，且对 `len < 16` 及一切非 16B 倍数尾部回退到逐字节标量循环（`cmpb + sbbq`）。
2. **`u32 / i32 / f32 / u64 / i64 / f64` 在 `x86_64_v2` 与 `baseline` 下的回退（`src/ops/count_wide_x86.zig`）**：
   - 原 `count_wide_x86.supported(T, lanes)` 对 128 位仅启用 `@sizeOf(T) == 2`（`u16/i16`），导致全部 6 种 32/64 位类型（`u32, i32, f32, u64, i64, f64`）在 `x86_64_v2` 与 `baseline` 下同样回退为单向量 `movmskps`/`movmskpd` + `popcnt`/查表循环加逐元素标量尾部。

## 2. 架构与实现设计

1. **`src/ops/count_x86.zig`（319 行，扩展 16-lane SSE2/`x86_64_v2` 支持）**：
   - 保持 `lanes == 32`（AVX2）代码路径 **100% 逐字节不变**。
   - 新增 `lanes == 16`（`count16`）：
     - `len < 16`：采用界内首尾对加载 `countEnds(T, {8, 4, 2}, src, predicate)` + `pmovmskb128` + 重叠位掩码移位，彻底消除标量循环且绝不越界读取 `PROT_NONE` 保护页；
     - `16 <= len <= 64`（`countLastGroup16`）：1–4 个重叠 16B 向量加载（在 `!has_popcnt` 且 `len == 64` 时直接走 4 路 `psubb + psadbw` 避免 64 位 SWAR popcount）；
     - `65 <= len <= 4032`（`countMedium16`）与 `len > 4032`（`countLong16`）：16B 对齐序言（`lead`）+ 4 路 16B `psubb` 累加（`accumulateMatches16`）+ `psadbw`（`llvm.x86.sse2.psad.bw`）水平归约 + 重叠尾组 `countLastGroup16`。
2. **`src/ops/count_wide_x86.zig`（542 行，扩展全 8 种宽类型 128 位支持）**：
   - 将 `supported` 放开至 `!has_avx2 and has_sse2 and bytes == 16`（覆盖 `u16, i16, u32, i32, f32, u64, i64, f64`），同时保持 `bytes == 32`（AVX2）**100% 逐字节不变**（`21,103` 字节 `.text` 0 差异）。
   - 短/中长度（`countShort` / `countSmallGroup` / `countMediumGroup`）：`len < lanes` 采用 `loadPair16` + `movmskps128`/`movmskpd128`；`1..8` 个 16B 向量采用 `packssdw128 + packsswb128 + pmovmskb128`（32 位）或 `pairBits64Sse2`（64 位）合并为单次有界位计数（2 位掩码直接用 `b - (b >> 1)`）。
   - 长切片主循环（`countAlignedLoop`）：32 位与 `x86_64_v2` 64 位 / `f64` 采用 8 向量展开 4 路 `psubd`/`psubq` 向量通道累加；在 `baseline`（`!has_sse42`）下对 `u64/i64` 采用 4 路展开 `movmskpd128`（`b - (b >> 1)`），触发 LLVM `combineMOVMSK` 消除每向量 2 条 `pshufd $0xf5` 与 1 条 `psubq`。

## 3. 四核双序同 ELF 实测对照（P 核 `6, 12` + E 核 `18, 20`）

同一 ELF 链接 `head_a`、`head_b`（A/A 对照）、`cand`、`hwy_clang`（Clang 21.1.8，Pinned Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`）与 `hwy_gcc`（GCC 13.3.0），在四核 `6, 12, 18, 20` 上正反交替测量 7 种代表类型（`u8, i8, u16, u32, f32, u64, f64`）× 7 种长度（`7, 15, 31, 64, 255, 1024, 16384`）× 2 种对齐偏移（`0, 1`）共 98 个用例（8 份 CSV 独立重算）：
- **对最快 Highway 胜率**：
  - `x86_64_v2`：**98 / 98（100% 胜出，最低 `1.007×`）**
  - `baseline`：**98 / 98（100% 胜出，最低 `1.041×`）**

### 3.1 按类型四核几何均值汇总表

| 类型 | `v2` `HEAD/Cand` | `v2` `bestHW/Cand` (`[min..max]`) | `v2` `ClangHW/Cand` | `v2` `GccHW/Cand` | `base` `HEAD/Cand` | `base` `bestHW/Cand` (`[min..max]`) | `base` `ClangHW/Cand` | `base` `GccHW/Cand` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **`u8`** | **1.915×** | **1.422×** (`1.06..1.85×`) | 1.479× | 1.488× | **2.762×** | **1.499×** (`1.05..2.08×`) | 1.500× | 1.898× |
| **`i8`** | **2.025×** | **1.389×** (`1.01..1.92×`) | 1.450× | 1.653× | **3.450×** | **1.517×** (`1.04..2.10×`) | 1.525× | 2.055× |
| **`u16`** | **0.999×** | **1.439×** (`1.16..1.61×`) | 1.446× | 1.668× | **0.998×** | **2.567×** (`1.09..5.32×`) | 2.567× | 3.337× |
| **`u32`** | **1.457×** | **1.393×** (`1.06..1.77×`) | 1.448× | 1.560× | **1.933×** | **1.931×** (`1.15..2.84×`) | 1.931× | 4.661× |
| **`f32`** | **1.565×** | **1.477×** (`1.06..1.92×`) | 1.494× | 1.820× | **2.032×** | **1.965×** (`1.17..3.01×`) | 1.965× | 5.122× |
| **`u64`** | **1.331×** | **1.411×** (`1.13..1.64×`) | 1.413× | 1.833× | **1.132×** | **1.259×** (`1.14..1.39×`) | 1.259× | 3.138× |
| **`f64`** | **1.547×** | **1.532×** (`1.14..1.79×`) | 1.532× | 1.984× | **1.582×** | **1.710×** (`1.14..2.02×`) | 1.710× | 6.023× |
| **全 98 项总 GM** | **1.513×** | **1.437×** (`AA=1.0004×`) | **1.466×** | **1.708×** | **1.823×** | **1.737×** (`AA=0.9991×`) | **1.738×** | **3.455×** |

## 4. 四档位严格 ISA 审计与 QEMU 保护页验证

1. **`isa_audit.x86.verify` 四档位严格审计**（见 `count_sse_x86.tar.gz` 内 `isa_audit.json`）：
   - `baseline`（22 函数，5,930 条指令）：仅 `['cmov', 'nopl', 'sse', 'sse2']`（零 `popcnt`、零 `sse4_1`/`sse4_2`、零 `avx`）— **PASS**。
   - `x86_64_v2`（22 函数，4,780 条指令）：仅 `['cmov', 'nopl', 'popcnt', 'sse', 'sse2', 'sse4_1', 'sse4_2']`（零 `avx`）— **PASS**。
   - `baseline+avx2+popcnt`（22 函数，4,848 条指令）：仅 `['avx', 'avx2', 'cmov', 'nopl', 'popcnt']`（零 `bmi`/`bmi2`/`lzcnt`）— **PASS**。
   - `x86_64_v3`（22 函数，4,816 条指令，`.text` 与修改前 `21,103` 字节逐字节一致）：仅 `['avx', 'avx2', 'bmi2', 'cmov', 'nopl', 'popcnt']` — **PASS**。
   - 3 项跨档位负向检查全部按预期拒绝。
2. **QEMU 8.2.2 保护页验证**（`tests/guard_pages.zig` 含 `count_wide_guard_pages.zig`）：
   - `-mcpu=x86_64_v3` on `-cpu Haswell`：**46/46 全部通过**
   - `-mcpu=x86_64_v2` on `-cpu Nehalem`：**44/44 通过**（2 项 AVX2 专属跳过）
   - `-mcpu=baseline` on `-cpu qemu64`：**44/44 通过**（2 项 AVX2 专属跳过）
