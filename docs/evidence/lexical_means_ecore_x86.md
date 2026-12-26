# Hetu lexical `lexicalMeans` Gracemont E 核缺口消除：精确三步 Markstein FMA 除法 + 混合单 16B 解包

## 1. 背景与根因

在 `0ed6629` 上，`lexicalMeans`（`lexical_ordered.zig` + `lexical_short.zig` + `lexical_tiles.zig`）在 Raptor Cove P 核上对最快 Highway 领先 `1.09–1.27×`，但在 Gracemont E 核上对 16..768 宽行全面落后 **12–30%**（`w>=16, t>1` 仅 `0.8267×` bestHW，最低 `32:17` 仅 `0.70×`，甚至在 11/14 形状上落后 Fearless）。

根因定位与反汇编证实：
1. **非流水线化 `vdivpd` 堵塞**：Gracemont 的 128 位 FP 除法器被 8 条背靠背 256 位 `vdivpd` 堵塞，导致仅换解包方式（V1）E 核仍停在 `0.817×`。
2. **LLVM 拆裂 16B 加载**：原有 `@shuffle` 写法被 LLVM 拆成 `vmovq` + `vpbroadcastq` + 两次 `vpunpcklwd`（双 8B 加载 + shuffle 端口竞争）。
3. **代码膨胀与栈溢出**：`prepared32` 重复展开 32 列尾循环，且 `width<=16` 内联进入 `lexicalMeans` 破坏了 `width==1` 的零 callee-saved 溢出快路径。

## 2. 方案与精确性证明（严守文件隔离：仅修改 `lexical_ordered.zig`、`lexical_short.zig`、`lexical_tiles.zig`）

1. **精确三步 Markstein Newton-Raphson FMA 除法（仅在 `has_fma` 目标启用；非 FMA 目标保持 IEEE 除法）**：
   - 预计算 `1..64` 的精确 IEEE `f64` 倒数表 `inv_table`（消除标量 `vdivsd` 延迟）；对 2 的幂 token 数直接走精确 `total * inv`。
   - 对非 2 的幂且 `has_fma`：`q = total * inv`；`r = fma(-q, count, total)`（由 Sterbenz 引理无舍入误差精确成立）；`exact = fma(r, inv, q)`。
   - **主代理独立数学复核**：对所有有限 BF16 累加和（从 `+0.0` 起加，按 IEEE 754 归约不可能产生 `-0.0`，且绝不溢出 `f64`），最终舍入前相对误差 `<= 2^-104 |total/count|`；对任意 `token_len < 2^50`，任意非精确 `f32` 半步点与真实商的距离 `>= 2^-102 |M| > 2^-104 |M|`，而精确 `f32` 半步点本身是精确 `f64` 值（`2^-104 << 0.5 ULP_f64 = 2^-53`），故 `f32(exact) == f32(total / count)` **逐位精确**；`±Inf` 与 `NaN` 均产生 `NaN` 并由 `q != q` 路由至冷路径 `repairColumns`。
2. **混合单 16B 加载 BF16 解包**：短宽（`width <= 20`）与短序列（`tokens <= 8`）使用顺序 `vpunpcklwd`/`vpunpckhwd`（零合并 shuffle），更宽更长序列使用零 shuffle 端口的偶奇移位/掩码（`accumulate8EvenOdd`），兼顾 P 核与 E 核。
3. **精简 `prepared32` 与收尾路径**：单份重叠 `Tile32` 循环（保持 L1i 紧凑）、`pow2` 4× / 非 `pow2` 2× token 展开、SIMD 8-wide `@max` token 越界预校验、专用 `width == 33` 与 `rem == 1` 标量尾、以及 `lexical_ordered.compute` 标 `noinline` 隔离 `width == 1` 入口帧。

## 3. 独立重算的四核性能证据（320 次运行：P 核 `6, 12` + E 核 `18, 20`，2 进程 × 14 轮，20 形状 × 2 偏移 = 160 单元）

原始 `summary.json`、320 份 `.ndjson`、`rejected_variants.md`（V1–V6b 演进与拒绝记录）及四档 `isa_audit*.json` 归档于 [lexical_means_ecore_x86.tar.gz](lexical_means_ecore_x86.tar.gz)。下表由主代理直接按 `(case, cpu)` 汇聚 `results[].timings_ns` 独立重算（与子代理报告小数点后 4 位完全一致）：

| 分组（按 `(case, cpu)` 汇聚） | `HEAD/Cand` GM | `bestHW/old -> bestHW/Cand`（胜率） | `bestFS/old -> bestFS/Cand`（胜率） | 未改动 `fixed8` A/A |
|---|---:|---:|---:|---:|
| **P 核 `[6, 12]` 全部（`n=80`）** | **1.0943×** | `1.4728×` → **1.6117×**（**80/80**） | `1.5979×` → **1.7486×**（**80/80**） | `0.9947×` |
| **P 核 `w>=16, t>1`（`n=56`）** | **1.1381×** | `1.2731×` → **1.4490×**（**56/56**） | `1.3695×` → **1.5587×**（**56/56**） | `0.9975×` |
| **E 核 `[18, 20]` 全部（`n=80`）** | **1.3435×** | `1.0191×` → **1.3692×**（**76/80**） | `1.2401×` → **1.6661×**（**80/80**） | `1.0003×` |
| **E 核 `w>=16, t>1`（`n=56`）** | **1.3313×** | **`0.8267×`** → **1.1006×**（**52/56**） | `0.9917×` → **1.3202×**（**56/56**） | `1.0000×` |
| **4 核全部（`n=160`）** | **1.2125×** | `1.2251×` → **1.4855×**（**156/160**） | `1.4077×` → **1.7069×**（**160/160**） | `0.9975×` |
| **4 核不含 `4096:1`（`n=152`）** | **1.2247×** | `1.1095×` → **1.3588×**（**148/152**） | `1.2840×` → **1.5725×**（**152/152**） | `0.9974×` |

全 160 单元中相对最快 Highway 的最低单元为 **`0.987×`**（`129:32:1024:1` c20，基线曾为 `0.825×`），全 160 单元对最快 Fearless **160/160 全部胜出**。

## 4. 保留的负结果（完整表见归档 `rejected_variants.md`）
- **V1（仅换偶奇解包保留 `vdivpd`）**：E 核停在 `0.817×` bestHW — 拒绝。
- **V3a（16 列 tile）**：行指针重载翻倍，P 核回退至 `1.039×`（最低 `0.767×`）— 拒绝。
- **V4a（全顺序 `vpunpck`）**：E 核略高（`1.106×`）但 P 核宽 tile 慢 6–11% — 拒绝。
- **V4b（`vpmovzxwd` 载入折叠）**：P 核严重回退至 **`0.895×` HEAD** — 拒绝。

## 5. 验证门禁
- **全函数四档位真实 `iced_x86` ISA 审计**：`baseline`（10 函数 / 8,199 条 / `fma=0, tzcnt=0`）、`x86_64_v2`（10 / 7,926 / `fma=0, tzcnt=0`）、`baseline+avx2+popcnt`（10 / 4,908 / `vdivpd=103, fma=0, tzcnt=0`）、`x86_64_v3`（10 / 5,878 / `vdivpd=0, fma=214`）全 **PASS**；负向 `v3-as-baseline+avx2+popcnt` 按预期拒绝。
- **QEMU 三档保护页与全 65,536 BF16 门禁**：`lexical_ordered`（5/5）与 `lexical_tiles`（3/3）在 `qemu64`、`Nehalem`、`Haswell` 及 `-fno-llvm` 下全部通过。
- **工程门禁**：`zig build test-lexical`、`test-workloads`（含 `fixed8` vs `lexicalMeans` NaN 一致性校验）、`test-workloads-memory`、`test-workloads-audit`、`bench-gate`（均 `-Doptimize=ReleaseFast`）全部 **PASS**。
