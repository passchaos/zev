# x86-64 `.x86_vpclmul` 分发档位、流式 CRC 库级对照与冻结 Vort CRC 留出复验

## 1. 背景：打通运行时 `Plan` 到 256 位 `VPCLMULQDQ + CRC32Q` 混合内核的最后一公里

在 [crc_x86_vpclmul_parallel.md](crc_x86_vpclmul_parallel.md) 中，`bench/workloads/crc_vpclmul.zig` 已实现 256 位 VEX `VPCLMULQDQ`（8×YMM = 256 B/轮）与双发射 `VPCLMULQDQ + 3-way CRC32Q` 混合内核（Castagnoli `>= 3520 B` 每轮 352 B），但运行时分发模型（`src/dispatch/model.zig` / `src/build/profiles.zig`）此前仅注册了 128 位 `.x86_pclmul` 与 `.x86_sse42`。

在未改动的 `124fc8b` 上执行库级 `tools/benchmark_crc.py` 与 `tools/calibrate_vort_crc.py` 暴露了这一分派缺口：P 核 6 上 `plan_available` 仅跑在 128 位 `.x86_pclmul`（`~40.8 GB/s` IEEE、`~38.4–40.9 GB/s` Castagnoli），落后 `-Dcpu=native` 的 `native_inline` 达 **1.94–2.39×**（Vort IEEE/Castagnoli 留出集相对 `native_inline` 仅为 `0.625×` / `0.443×`）。

## 2. 模块化实现（全部改动文件 `<= 404` 行）

| 文件 | 状态 | 行数 | 职责 |
|---|---|---:|---|
| `src/dispatch/model.zig` | 修改 | 77 | 新增 `.x86_vpclmul` 枚举档位 |
| `src/dispatch/feature_rules.zig` | 修改 | 56 | 注册 CPUID Leaf 7 `ECX[10]` 与 Linux `/proc/cpuinfo` `vpclmulqdq` 探测规则 |
| `src/build/profiles.zig` | 修改 | 84 | `.x86_vpclmul` 编译目标特征集（`sse4_2 + pclmul + xsave + avx2 + vpclmulqdq`） |
| `src/dispatch/tests.zig` | 拆分精简 | 404 | 从 529 行精简至 404 行，保持全部既有选择器单测 |
| `src/dispatch/cpuinfo_tests.zig` | 新增 | 158 | 独立承载 `probe`/`ThreadHost`/`cpuinfo` 单测，新增 `vpclmulqdq` OS-AVX 状态缺失与特征回退测试 |
| `src/build/{crc_comparison,workload_tests,restricted_tests}.zig` | 修改 | `<=133` | 将 `.x86_vpclmul`（`requires_len = 128`）接入流式 CRC、工作负载与受限客体测试 |
| `tests/{workloads,workload_guard_pages,restricted_execution}.zig` | 修改 | `<=189` | 校验 `.x86_vpclmul` 保护页边界、增量一致性与 QEMU `qemu64` 受限回退 |
| `bench/comparison/crc/trace.zig` | 修改 | 171 | 支持 `.x86_vpclmul` 路由计数审计 |

## 3. 流式 CRC 库级端到端对照（`tools/benchmark_crc.py`，3 独立进程 × 22 轮正反交错）

固定 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`（同二进制内含 `highway_static`、`highway_dynamic`、`highway_native`，逐长度取最快档作为 `bestHW`），每进程在计时前验证 `17,024` 组偏移/长度/初值/增量组合；`bench_p6` 与 `bench_e18` 均通过 `tools/check_crc_evidence.py --check-sources` 与独立 `direct`/`auto` 消费程序严格 ISA 审计（`direct_text = 372,073 B`、`auto_text = 426,697 B`、`Plan = 472 B`，`x86_vpclmul` 对象 `772` 条指令且受 `XGETBV` 守卫）：

### 相对最快 Highway 的几何均值加速比（升级前后对比）

| 核心与多项式 | `124fc8b` `plan_available` (`>=128B`) | **新 `.x86_vpclmul` `plan_available` (`>=128B`)** | **新 `.x86_vpclmul` 全长 (`0..16 MiB`)** | **`specialized_object` (`>=128B`)** | **`native_inline` (`>=128B`)** |
|---|---:|---:|---:|---:|---:|
| **P 核 6 — IEEE CRC-32** | 5.564× | **8.234×** | **4.927×** | **8.430×** | **8.520×** |
| **P 核 6 — Castagnoli CRC-32C** | 6.051× | **9.523×** | **10.642×** | **9.568×** | **10.492×** |
| **E 核 18 — IEEE CRC-32** | 5.311× | **5.524×** | **4.313×** | **5.685×** | **5.591×** |
| **E 核 18 — Castagnoli CRC-32C** | 5.759× | **6.953×** | **8.785×** | **7.051×** | **7.312×** |

典型长度中位数（P 核 6，新 `.x86_vpclmul` `plan_available` vs 最快 Highway）：
- **IEEE CRC-32**：`128 B` **2.89 ns vs 113.9 ns（39.4×）**、`4 KiB` **51.9 ns vs 362.6 ns（7.0×，`~78.9 GB/s`）**、`64 KiB` **826 ns vs 4,133 ns（5.0×，`~79.3 GB/s`）**、`1 MiB` **17.2 µs vs 69.6 µs（4.0×）**、`16 MiB` **656 µs vs 1,170 µs（1.78×）**。
- **Castagnoli CRC-32C**：`16 B`（`.x86_sse42`）**1.65 ns vs 111.0 ns（67.2×）**、`4 KiB` **44.6 ns vs 414.3 ns（9.3×，`~91.8 GB/s`）**、`64 KiB` **757 ns vs 4,166 ns（5.5×，`~86.6 GB/s`）**、`1 MiB` **17.6 µs vs 70.9 µs（4.0×）**。

## 4. 冻结 Vort CRC 调用序列留出复验（`tools/calibrate_vort_crc.py`，5 独立进程配对中位）

对照干净检出的 Vort `e3146d052d12469dee4a54a6524ccc883a14225b`（真实 stored-gzip 35 次更新 / `2,186,022 B` 与 QEMU 9.2 VHDX 9 次更新 / `73,728 B`），全部 5 个阈值构建的 `direct`/`auto` 消费程序均通过 `instruction_audit.json`，归档通过官方 `tools/check_vort_crc_calibration.py` 复算校验：

| 多项式与留出集 | 基线 `Plan` (µs) | Vort 原路径 (µs) | Highway 最快档 (µs) | **Zev `plan_planned` (µs / 吞吐)** | **vs 最快 Highway** | **vs Vort 原路径** | **vs `native_inline`（95% CI）** |
|---|---:|---:|---:|---|---:|---:|---|
| **IEEE CRC-32**（`prefer_from=128`） | 3,431.64 | 56.940 | 145.469 | **27.454 µs（79.62 GB/s）** | **5.299×** `[5.102, 5.299]` | **2.074×** `[1.966, 2.079]` | **1.040× `[1.029, 1.053]`（`eligible: true`！）** |
| **CRC-32C**（`prefer_from=0`） | 111.20 | 113.039 | 5.066 | **0.718 µs（102.65 GB/s）** | **7.054×** `[6.987, 7.083]` | **157.385×** `[152.3, 157.4]` | **1.078× `[1.011, 1.086]`** |

- **关键结论**：加入 `.x86_vpclmul` 后，IEEE 留出集 `plan_planned` 从 `59.76 µs` 降至 **`27.45 µs`**，首次在严格准入判据下同时击败 `plan_baseline`（**124.9×**）、Vort 原路径（**2.07×**）、最快 Highway（**5.30×**）乃至 `native_inline`（**1.040×**，`critical_regressions: []`，达成 `eligible: true`）；CRC-32C 留出集从 `1.867 µs` 降至 **`0.718 µs`（102.65 GB/s）**，为最快 Highway 的 **7.05×**、Vort 原路径的 **157.4×**（默认库策略依规保持不变，`default_library_policy_changed: false`）。
- 另核实 `tools/benchmark_vort_integration.py` 与 `bench/vort_integration/{build,kernels}.zig` 显式硬编码测试 AArch64 静态 `arm_pmull` 部署（`ieeePmull`/`castagnoliPmull` 与 `-Dcpu=baseline+aes+crc`），在 x86-64 上按设计以退出码 2 拒绝。

## 5. 独立门禁复核

1. `zig build test`、`zig build check-cross`（14 跨平台目标）、`zig build bench-gate -j1`（既有归档零破坏）与 `python3 -m unittest discover -s tools`（`113/113` 通过）全部 **PASS**。
2. `test-workloads-audit`、`test-workloads-paths`（实测 `ieee` 与 `castagnoli` 均命中 `selected=x86_vpclmul`）、`restricted-execution-audit`、`profile-execution-audit`、`test-thread-plan-audit`、`test-hotpath-audit` 与 `test-workloads-memory` 保护页全部 **PASS**。
3. 真机与 `qemu-x86_64-static -cpu qemu64` 执行 `zev-restricted-execution`：真机 `extras=3`（`x86_v3`、`x86_vpclmul`、`x86_sse42`）通过 `8,224` 组输入，`qemu64` `limited` 模式 `extras=0` 安全回退至 `base` 并拒绝强制 `.x86_vpclmul` 请求。
