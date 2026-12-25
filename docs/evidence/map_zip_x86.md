# x86-64 SSE2/AVX2 切片变换 `z.map` 与 `z.zip` 重构证据（`src/ops/transform_x86.zig`）

本轮针对全部 10 种元素类型（`u8/i8/u16/i16/u32/i32/f32/u64/i64/f64`）上的切片级变换原语 `z.map` 与 `z.zip`，彻底消除了 ReleaseFast 入口残余别名比较、LLVM 8× 过度展开序言以及全部短切片/非对齐尾部的逐元素标量回退，同时 100% 保持原位精确别名安全（`dst == src`, `dst == a`, `dst == b`, `dst == a == b`）与零虚构 lane 契约。

## 1. 关键代码变更与结构
- **`src/ops/transform_x86.zig`（新建，639 行）**：
  - **零帧指针收缩短路径与 `<= 2*N` 快路径**：`len < N` 尾跳至 `noinline mapShort`/`zipShort`（纯 128 位 XMM，零 YMM、零 `vzeroupper`、零栈溢出）；`N <= len <= 2*N` 直接执行 1–2 个向量且不建栈帧。
  - **无 STLF 匹配的 16B 以下读写器（`loadSub16_{8,4,2}` / `storeSub16_{8,4,2}`）**：用真实界内元素填满 128 位 XMM（零虚构 `0`/`NaN` 通道），执行单次 `transform(Half, ...)` 并以匹配 2 的幂次宽读写避免原位 STLF 停顿。
  - **原位别名安全的批量循环与重叠尾公式（`safe_end`）**：`tail = len & (N - 1); safe_end = (len - tail) - (if (tail >= 2) N else 0)`。整倍数走并行突进步进（`map` 8× AVX2 / 4× SSE2，`zip` 4×，基址+disp8 保微融合）；`tail == 1` 追加 1 个不重叠标量项；`tail >= 2` 在写出前同时预载倒数第二全向量 `[safe_end..safe_end+N)` 与末尾重叠向量 `[len-N..len)`，严格保证非幂等变换在全部 4 种原位别名下零重复作用且不越界。
  - **L1D 外冷流式 64B 步进辅助（`noinline mapStream` / `zipStream`）**：超过 L1D 阈值后切换为单缓存行 64B 步进以维持 Gracemont E 核 IP-stride 硬件预取满带宽。
- **`src/memory.zig`（21 行）**：`assertTransformAlias` 对齐 `filterInto` 使用 `if (@inComptime() or std.debug.runtime_safety)`，保留 Debug/ReleaseSafe/comptime 全部安全检查，消除 ReleaseFast 入口残余比较指令。
- **`src/algorithms.zig`（121 行）**：在 `!@inComptime() and comptime x86.supported(T, D.N)` 时路由至 `transform_x86.zig`。
- **`src/ops/transform_tests.zig`（新建，270 行）与 `tests/map_zip_guard_pages.zig`（新建，243 行）**：覆盖全部 10 类型、`0..129`/流式边界长度、全部非幂等原位别名模式、禁虚构零/NaN 哨兵校验、全对齐偏移、`comptime` 求值、前后 `PROT_NONE` 与 `PROT_READ` 只读后缀保护页。

## 2. 四核双序同 ELF 原始 CSV 独立重算（783,840 行，i9-13900K）
实验配置：P 核 `6, 12` 与 E 核 `18, 20`，3 进程 × 20 轮/核（`fwd`/`rev` 交替），23 组长度（`0..65536`），12 个代表性 `map`/`zip` 核（`u8/u16/u32/f32/f64` 覆盖 `satadd/affine/mul/avgfloor/fma/round/clz/add/minnum`），分离与原位两种模式均在计时前完成逐比特精确性核验。同 ELF 对比 HEAD `c2e3d4d`、A/A 对照、Pinned Highway `cf2ce3b1`（Clang-21 + GCC-13，取单点最快 `bestHW`）及 Fearless SIMD `0.4.1`。以下数值全部由主工作区脚本从 12 份原始 CSV（783,840 行 / 2,208 单元）独立复算：

- **分离模式（`disjoint`，1,104 单元）**：
  - A/A 校准：`GM = 1.0003`，`median = 1.0000`（`p05 = 0.9779`, `p95 = 1.0176`）；
  - **总几何均值**：**1.387× HEAD**（P **1.313×** / E **1.466×**）、**1.208× bestHW**（P **1.137×** / E **1.283×**；`hwyC 1.282×`, `hwyG 1.335×`）、**1.549× Fearless**。
- **原位别名模式（`inplace`，1,104 单元）**：
  - A/A 校准：`GM = 1.0012`，`median = 1.0000`（`p05 = 0.9971`, `p95 = 1.0109`）；
  - **总几何均值**：**1.177× HEAD**（P **1.114×** / E **1.242×**）、**1.265× bestHW**（P **1.244×** / E **1.287×**；`hwyC 1.297×`, `hwyG 1.373×`）、**1.251× Fearless**。

| 内核 | Disjoint: HEAD/c | Disjoint: bestHW/c (P / E) | Disjoint: FL/c | Inplace: HEAD/c | Inplace: bestHW/c (P / E) | Inplace: FL/c |
|---|---:|---:|---:|---:|---:|---:|
| `map_u8_satadd` | **1.81×** | **1.31×** (1.16 / 1.47) | 1.59× | **1.49×** | **1.34×** (1.25 / 1.44) | 1.30× |
| `map_u8_affine` | **1.54×** | **1.31×** (1.21 / 1.42) | 1.49× | **1.29×** | **1.32×** (1.28 / 1.37) | 1.15× |
| `zip_u8_satadd` | **1.75×** | **1.36×** (1.23 / 1.50) | 1.60× | **1.50×** | **1.30×** (1.22 / 1.39) | 1.24× |
| `map_u16_mul` | **1.34×** | **1.18×** (1.13 / 1.24) | 1.56× | **1.13×** | **1.23×** (1.23 / 1.24) | 1.17× |
| `zip_u16_avgfloor` | **1.41×** | **1.24×** (1.19 / 1.30) | 1.36× | **1.21×** | **1.23×** (1.20 / 1.26) | 1.13× |
| `map_f32_fma` | **1.25×** | **1.08×** (1.04 / 1.13) | 1.57× | **1.05×** | **1.21×** (1.25 / 1.17) | 1.29× |
| `map_f32_round` | **1.31×** | **1.05×** (1.04 / 1.07) | 1.36× | **1.04×** | **1.14×** (1.20 / 1.09) | 1.08× |
| `zip_f32_add` | **1.42×** | **1.12×** (1.12 / 1.12) | 1.66× | **1.21×** | **1.20×** (1.26 / 1.15) | 1.39× |
| `map_u32_clz` | **1.23×** | **1.16×** (1.06 / 1.28) | n/a | 0.99× | **1.29×** (1.27 / 1.31) | n/a |
| `zip_u32_add` | **1.31×** | **1.11×** (1.08 / 1.13) | 1.71× | **1.18×** | **1.22×** (1.25 / 1.19) | 1.27× |
| `map_f64_fma` | **1.17×** | **1.09×** (1.08 / 1.10) | 1.56× | **1.04×** | **1.16×** (1.16 / 1.16) | 1.39× |
| `zip_f64_minnum` | **1.25×** | **1.58×** (1.34 / 1.85) | 1.63× | **1.10×** | **1.60×** (1.39 / 1.84) | 1.41× |

注：原位 `map_u32_clz` 相对刚优化后的 HEAD 为 `0.99×`（短/中 `0.96–0.98×`，对 `bestHW` 仍领先 `1.29×`）；原位 `map_f64_fma` 中段为 `0.88×` HEAD（总计 `1.04×` HEAD / `1.16×` `bestHW`），完整明细与 12 份原始 CSV 均归档保留。

## 3. 正确性、QEMU Haswell 保护页与四档位严格 ISA 审计（主工作区实测）
- **主工作区构建与单测**：`zig build test-core`（`ReleaseSafe` / `ReleaseFast` / `ReleaseFast -Dcpu=baseline` / `ReleaseFast -Dcpu=x86_64_v2`）、`test-memory`（`ReleaseFast`）与 `test-aarch64-compile test-riscv64-compile check-cross` 全通过。
- **QEMU 8.2.2 Haswell `PROT_NONE` + `PROT_READ` 保护页（`tests/guard_pages.zig`, `-OReleaseFast -target x86_64-linux-musl`）**：
  - `x86_64_v3`：**40/40 PASS**；
  - `baseline+avx2+popcnt`：**40/40 PASS**；
  - `baseline`：**38/38 PASS**（2 项 AVX2 专属用例 SKIP）。
- **四档位严格 ISA 审计（`isa_audit.x86.verify`, `allow_xgetbv=False`）**：
  - `baseline`：20 funcs / 3,253 insns，仅 `['cmov', 'nopl', 'sse', 'sse2']` — PASS；
  - `x86_64_v2`：20 funcs / 2,232 insns，仅 `['cmov', 'nopl', 'sse', 'sse2', 'sse3', 'sse4_1']` — PASS；
  - `baseline+avx2+popcnt`：30 funcs / 4,959 insns，仅 `['avx', 'avx2', 'cmov', 'nopl']`（零 BMI/FMA 泄露）— PASS；
  - `x86_64_v3`：30 funcs / 2,999 insns，仅 `['avx', 'avx2', 'bmi2', 'cmov', 'fma', 'nopl']` — PASS；
  - 负例验证：`x86_64_v3` 被 `baseline`、`x86_64_v2`、`baseline+avx2+popcnt` 三档全部严格拒绝 — PASS。

原始汇总、反汇编对比与 ISA 审计 JSON 归档于同目录 `docs/evidence/map_zip_x86.tar.gz`（注：12 份原始逐轮 CSV 共 46 MB 经高压缩打包；若超仓库体积预算仅保留压缩包，详见归档大小）。
