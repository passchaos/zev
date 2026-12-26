# x86-64 `baseline`（纯 SSE2）`filterInto`、`compressBitmapInto` 与 `expandBitmapInto` 全 10 类型向量化

## 1. 起点与模块化设计

此前 `filterInto`、`compressBitmapInto` 与 `expandBitmapInto` 已针对 AVX2（`x86_64_v3`）与 SSSE3+POPCNT（`x86_64_v2`）完成向量化，但通用可移植的 `baseline`（纯 SSE2，无 SSSE3/POPCNT/BMI）仍停留在逐块通用循环与纯标量逐位拷贝。

按职责拆分 7 个内聚模块（单文件均严格 `<= 436` 行），并在 `src/algorithms.zig`、`src/bitmap_compress.zig`、`src/bitmap_expand.zig` 仅做编译期精确门控（`x86_64 && stage2_llvm && sse2 && !ssse3`），保证 `x86_64_v2` 与 `x86_64_v3` 反汇编与 HEAD 完全一致：

| 模块 | 行数 | 职责 |
|---|---:|---|
| `src/ops/compact_baseline_tables.zig` | 219 | 单基址紧凑打包 LUT（`byte8`/`word4`/`dword4` 压缩与后缀展开、`pop4_lut`） |
| `src/ops/compact_baseline_qword.zig` | 184 | 64 位（`u64`/`i64`/`f64`）2 链并行 `bsfl` 与无分支 `shrl+adcq`/`shll+cmovncq+sbbq` |
| `src/ops/compact_baseline_x86.zig` | 299 | 纯 SSE2 原语（`pmovmskb`/`packsswb`/`movmskps`/`movmskpd`/`psadbw`）与非 BMI 内联 `bsfl`/`bsfq` |
| `src/ops/filter_baseline_x86.zig` | 436 | 4×128b 批量 `filterInto`（全 0 跳过、全 1 直拷、前瞻致密存储、稀疏 `bsf` 与精确前缀尾） |
| `src/bitmap_baseline_scan.zig` | 197 | SSE2 `fillSlice`、64B 全 0/全 1 `uniformEnd`/`uniformStart` 扫段、SSE2 SWAR+`psadbw` 计数 |
| `src/bitmap_compress_baseline_x86.zig` | 216 | 前向位图压缩（分块 LUT + qword 密度自适应 + 块 0 字节拆链 + `len<=16` 短路径） |
| `src/bitmap_expand_baseline_x86.zig` | 234 | 后向位图展开（SSE2 后缀展开 + qword 2 链并行 + 无 `memcpy` 稀疏暂存 + 短路径） |

## 2. 独立重算的四核同 ELF 性能证据（`baseline`，P 核 `6, 12` + E 核 `18, 20`，12 轮正反双序）

原始 CSV（`final_all10_core{6,12,18,20}.csv` 共 30,000 行 / 5,000 测点，`final_bitoff3_core*.csv` 共 2,000 测点）、演进与负结果记录 `EXPERIMENTS.md` 及四档 `isa_audit*.json` 归档于 [baseline_filter_bitmap_x86.tar.gz](baseline_filter_bitmap_x86.tar.gz)。下表由主代理直接独立重算：

### 2.1 全 10 类型对齐套件（`final_all10`，长度 `15, 64, 255, 1024, 16384` × 密度 `0, 5, 50, 95, 100%`；A/A GM `1.0054`，中位 `|1-AA|` `0.94%`）

| 操作 | 保守 `min(A,B)` 4 核 GM（P / E） | 均值 `avg(A,B)` 4 核 GM | `bestHW/Cand`（Clang / GCC） | `Fearless/Cand` |
|---|---:|---:|---:|---:|
| `filterInto` | **2.811×**（2.680 / 2.948） | **2.865×** | **8.00×**（8.02 / 22.21） | **7.65×** |
| `compressBitmapInto`（disjoint） | **1.573×**（1.464 / 1.691） | **1.606×** | **3.04×**（3.04 / 6.47） | **3.45×** |
| `compressBitmapInto`（in-place） | **1.676×**（1.542 / 1.822） | **1.709×** | **3.17×**（3.18 / 7.22） | **3.71×** |
| `expandBitmapInto`（disjoint） | **1.549×**（1.464 / 1.639） | **1.569×** | **1.96×**（1.97 / 3.12） | **3.32×** |
| `expandBitmapInto`（in-place） | **1.582×**（1.494 / 1.675） | **1.613×** | **2.11×**（2.12 / 3.61） | **3.71×** |

全 250 个 `(op, type, density)` 单元中 **0/250 个 `< 0.95×`**（保守最低 `0.952×` / 均值 `0.98×` 落在全 1 `@memcpy` 相同路径）。

### 2.2 非对齐 `bit_offset = 3` 套件（`final_bitoff3`，`u8/u16/u32/u64`，2,000 测点，A/A GM `1.0068`）
- `filterInto`：**2.750× cons / 2.800× avg**（**7.33×** bestHW、**6.54×** FS）
- `compressBitmapInto`：**1.448×–1.540× cons / 1.479×–1.571× avg**（**2.69×–2.81×** bestHW）
- `expandBitmapInto`：**1.578×–1.622× cons / 1.600×–1.653× avg**（**2.10×–2.25×** bestHW）
- 诚实记录：非对齐 `bit_offset = 3` 在极端保守 `min(head_a, head_b)` 下有 2 个单元落于 `0.928×` / `0.938×`（`compress u64 d50`，均值 `avg(A,B)` 下为 `~0.95–0.96×`），而对齐 `bit_offset = 0` 的 `u64 d50` 达到 `+16%..+23%`。

## 3. 保留的负结果（详见归档 `EXPERIMENTS.md`）
多平行 LUT 基址寄存器溢出、SSE2 `expandSuffixQwords2`（慢 26%）、`u64 d50` 无分支 `shr+adc`（双倍 L2 写入流量）、单链 64 位 `bsfq`（32 步串行依赖）、`expandSparse32` 被 LLVM 降级为 `callq memcpy` 等均已实测淘汰。

## 4. 验证门禁
- **单测**：`BitmapInto`（12/12）与 `filterInto`（12/12）在 `baseline` / `x86_64_v2` / `x86_64_v3` 及 `-fno-llvm` 下全部通过。
- **QEMU 保护页（`tests/guard_pages.zig`，`PROT_NONE` + `PROT_READ` 后缀）**：`qemu64`（`baseline`）**48+2/50**、`Nehalem`（`x86_64_v2`）**48+2/50**、`Haswell`（`x86_64_v3`）**50/50** 全通过。
- **全函数四档位真实 `iced_x86` ISA 审计**：`baseline`（98 函数 / 36,858 条 / **`tzcnt=0, popcnt=0`**）、`x86_64_v2`（85 / 25,310 / `tzcnt=0`，30 导出与 HEAD 逐指令一致）、`baseline+avx2+popcnt`（108 / 34,102 / `tzcnt=0`）、`x86_64_v3`（108 / 34,336，30 导出与 HEAD 逐指令一致）全 **PASS**，负向 `v2-as-baseline` 按预期拒绝。
