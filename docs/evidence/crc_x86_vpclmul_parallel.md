# x86-64 IEEE CRC-32 与 Castagnoli CRC-32C：严格 ISA 隔离的 8 路折叠、3 路并行 `CRC32Q` 与条件 256 位 `VPCLMULQDQ`

基线 `f209890`。本轮在不破坏任何已有 ISA 隔离档位（`base`、`x86_sse42`、`x86_pclmul`、`arm_pmull`、`arm_crc32`）与默认策略的前提下，拆分为 `bench/workloads/crc_sse42.zig` 与 `bench/workloads/crc_vpclmul.zig` 两个内聚模块，并补充 `src/intrinsics/x86.zig` 的 `carrylessMul256`、`crc32CWord64`、`crc32CDword`、`crc32CShort` 原语，全面升级 IEEE CRC-32 与 Castagnoli CRC-32C 内核：

## 核心架构与严格 ISA 隔离

1. **纯 `x86_pclmul`（与共享 AArch64 PMULL）**：
   - 将 128 位 `PCLMULQDQ` 主循环由 4 路（64 B/iter）升级为 8 路（128 B/iter，`len >= 256`）并行树归约；
   - 以纯 SSE2/NEON `foldTail128`（重叠 16 字节掩码加载 + 单次无进位乘折叠）+ 纯向量 `barrettReduce128` 彻底替代逐位 8 循环 `finishByte`（0 条 `pshufb`/`crc32`/`avx` 泄露）。
2. **纯 `x86_sse42`（`bench/workloads/crc_sse42.zig`）**：
   - 将单链 3-cycle 延迟受限的 `crc32q` 升级为 **3 路独立并行 `crc32q` 流**（3×3072B / 3×1024B / 3×256B / 3×64B / 3×32B）加 64/32/16/8 位展开收尾；
   - 目标无 `pclmul` 时采用纯 SSE4.2 GF(2) 平衡树查表合并（`x86_sse42` 对象经 ISA 审计为 `['nopl', 'sse4_2']`，0 条 `pclmul`/`avx`/`pshufb`）；目标含 `pclmul` 时编译期切换至 `PCLMULQDQ + crc32q` 移位合并。
3. **编译期条件 256 位 `VPCLMULQDQ`（`bench/workloads/crc_vpclmul.zig`）**：
   - 仅在编译目标启用 `avx2 + vpclmulqdq`（如 `-Dcpu=native`）时启用 8×YMM（256 B/iter）`vpclmulqdq` 折叠；
   - 对同时具备 `sse4_2` 的 Castagnoli 长输入（`>= 3520 B`），进一步运行 **Port 5（256 位 `vpclmulqdq`）+ Port 1（3 路并行 `crc32q`）双端口混合内核**（352 B/iter）。

## 四核原始样本独立重算结果（CPU 6, 12, 18, 20 × 3 进程 × 24 轮）

同 ELF 链接旧 Zev（`f209890`）、候选 Zev（含 A/A 组）、仓库原有 Highway 适配器（`hwy_repo`），以及使用 pinned Highway `cf2ce3b1`（Clang 21 + GCC 13）构建的**强化参考**：4 路 128 位 PCLMUL `hwy_strong4`、256 位 VPCLMUL `hwy_vpclmul` 与 3 路并行 `ref_crc32c_3way`。下表由父侧直接从 `raw_matrix.jsonl.gz` 逐轮独立重算（中位吞吐 GB/s，比值 `>1.0×` 表示新 Zev 更快）：

| 档位与负载 | P 核 (6,12) 吞吐 | P 核 `old/new` | P 核 `强对照/new` | E 核 (18,20) 吞吐 | E 核 `强对照/new` |
|---|---:|---:|---:|---:|---:|
| **IEEE `x86_pclmul` 143B（15B 尾）** | **33.27–36.91 GB/s** | **13.23–13.28×** | **1.284×**（`hwy_strong4`） | **18.89–20.85 GB/s** | **1.170–1.183×** |
| **IEEE `x86_pclmul` Vort 冻结序列** | **39.00–43.67 GB/s** | **1.07×** | **1.001–1.005×**（`hwy_repo` ~2.7×） | **33.74–34.06 GB/s** | **1.001–1.002×** |
| **IEEE `native` (`vpclmul256`) 4 KiB** | **84.77–85.78 GB/s** | **1.97×** | **1.011×**（`hwy_vpclmul`） | **30.64–32.20 GB/s** | **1.008×** |
| **IEEE `native` Vort 冻结序列** | **76.60–86.44 GB/s** | **1.90–2.06×** | **0.996–1.001×**（`hwy_vpclmul`） | **33.42–34.03 GB/s** | **1.000×** |
| **Castagnoli `x86_sse42` 4 KiB / 64 KiB** | **38.36–43.06 GB/s** | **3.66–3.89×** | **0.979–0.994×**（无 PCLMUL 对有 PCLMUL） | **28.53–28.92 GB/s** | **1.020–1.048×** |
| **Castagnoli `x86_sse42` Vort 序列** | **41.91–42.51 GB/s** | **3.85–3.86×** | **0.978×**（无 PCLMUL） | **30.33–31.26 GB/s** | **0.985–0.987×** |
| **Castagnoli `native` 混合 4 KiB** | **90.44–96.08 GB/s** | **2.20–2.22×** | **1.122–1.137×**（`hwy_vpclmul`） | **40.29–40.32 GB/s** | **1.203–1.209×** |
| **Castagnoli `native` 混合 1 MiB** | **87.43–88.24 GB/s** | **2.03–2.12×** | **1.031–1.082×**（`hwy_vpclmul`） | **46.07–46.08 GB/s** | **1.343–1.345×** |
| **Castagnoli `native` 混合 Vort 序列** | **93.04–96.06 GB/s** | **2.18–2.24×** | **1.151–1.184×**（`hwy_vpclmul`） | **42.86–43.64 GB/s** | **1.298–1.309×** |

### 公开保留的边界、验证与严格 ISA 审计

- **透明边界**：纯 `x86_sse42` 在无 `pclmul` 约束下经查表合并，相对带 `pclmul` 的 `ref_crc32c_3way` 在 P 核 64 KiB/Vort 差约 `2%`（`0.978–0.980×`，相对旧版 Zev 提速 **3.85–3.89×**）；IEEE `native` 在 64 KiB–1 MiB 与强化 `hwy_vpclmul` 处于 `0.987–0.999×` 带宽平台（相对旧版提速 **1.93–1.98×**）。A/A 控制 207/216 落在 `[0.97, 1.03]`，其余 9 组为 16 MiB DRAM 抖动及 ~4 ns 1 周期量化。
- **验证与 ISA**：
  - 工作区直接通过 `test-workloads`、`test-workloads-memory`（含新增双页边 `PROT_NONE` CRC 保护页测试）、`test-workloads-audit`、`test-workloads-paths`、`test-intrinsics`（含 `carrylessMul256`/`crc32C*`）、`test-intrinsics-negative`（ReleaseSafe / ReleaseFast / native）及 AArch64 `test-workloads-compile`（加隔离 QEMU 6,208 组与 33,198 组增量/偏移/标准校验值 `cbf43926`/`e3069283`）；
  - 严格 ISA 审计确认 `x86_pclmul` 仅含 `['nopl', 'pclmul', 'sse', 'sse2']`、`x86_sse42` 仅含 `['nopl', 'sse4_2']`、`x86_native` 仅在启用对应特性时发 `vpclmulqdq`。

[四核原始样本、摘要与多档位 ISA 审计归档](archives.md) (`crc_x86_vpclmul_parallel_screen.tar.gz`)。
