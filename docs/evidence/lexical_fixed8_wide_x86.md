# Hetu lexical `fixed8` 32 列宽行内核（守卫精确倒数乘法）与 NaN 语义收敛

## 1. 起点与硬件根因定位

在 `06f44a3` 回退前置校验融合后，冻结宽行形状 `WIDTH = 4096` 上 Zev `fixed8` 落后最快 Highway
13–14%（`4096:11` 为 `0.864×`、`4096:24` 为 `0.871×`），且 `fixed8` 与 `lexicalMeans` 在非有限输入上存在
312 处 NaN 载荷/符号分歧（见 [lexical_nan_mismatch.md](lexical_nan_mismatch.md)）。

第一版 32 列 `vdivpd` 宽核在 P 核上大胜（`1.29–1.48×`），但在 Gracemont E 核 `4096:11` 上回退至
`0.821×`（相对 Highway `0.710×`）。在 E 核 18 上用 `perf stat` 定位出真正瓶颈：
- 并非访存或指令数问题（v1 的 L2 命中更少 `4.3k vs 5.9k`、`mem_bound_stalls.load` 更少 `30.6k vs 39.8k`、退休 uop 更少 `244k vs 255k`），
- 而是 `cpu_atom/topdown_be_bound.non_mem_scheduler/` 暴增 **+107k–238k slots**（`495k vs 257k`）：
  1. 每 32 列连续 8 条 256 位 `vdivpd` 把 Gracemont 的 38 项 FP 调度器堵死在非流水线化 128 位除法器之后；
  2. 在 4 块收尾循环里直接调用 `repairBlock` 导致 LLVM 每轮无条件溢出 4 个 YMM 寄存器。

## 2. 方案与精确性证明（`bench/workloads/lexical_wide.zig`，291 行）

1. **32 列分块 + 成对 16B 加载**：每轮累加 32 列（8 个 `D4` `f64` 累加器），16B 加载把两个 BF16 视作 32 位对（偶列左移 16、奇列掩码 `0xffff0000`），避免 shuffle 端口竞争；仅在多趟（`width >= 64`）且 `tokens.len <= 64` 时预构建行指针表 `rows_buf`，单趟跳过栈缓冲。
2. **守卫精确倒数乘法（零热路径 YMM 溢出）**：
   - 热路径用 `inv = 1.0 / count` 做 `vmulpd`，仅做一次 pass 级合并守卫：
     - 任意有限 BF16 都是 `2^-133` 的整数倍且 `<= 3.39e38`，故非零和满足 `|total| >= 2^-133`，`inv` 与 `total * inv` 均不会在 `f64` 下溢或上溢，恒有 `|total * inv - total / count| <= 2 ULP_f64`。
     - 对所有正常 `f32`（`|q| >= 2^-126`），`f64 -> f32` 舍入边界位于 `low29 == 0x1000_0000`，因此除非 `low29 ∈ [0x0fff_fffe, 0x1000_0002]`（概率 `5 / 2^29 ≈ 1e-8`，精确 BF16 半步点如 `k/6` 的 `low29 == 0` 永不触发），`f32(total * inv)` 与 `f32(total / count)` 逐位相等。
     - `f32` 上溢边界（`0x7f7fffff`/`0x7f800000`）与下溢边界（`0x00000000`/`0x00000001`）对应的 1-ULP 邻点舍入到同一 BF16；非零 `f32` 次正规数（`(abs(f32) -% 1) < 0x007f_ffff`）与 NaN（`mean != mean`）由同一 pass 级守卫捕获。
   - 冷路径 `noinline repairExact` 直接重读仍在 L1 的当前 32 列并用精确 `vdivpd` 重算，仅对真正含 NaN 的块降级到有序标量 `repairBlock`，不传 `&totals` 指针因而热路径 **0 次 YMM 栈溢出**。
3. **非 BMI 目标 ISA 洁净**：审阅中捕获 `rowCount()` 的 `@ctz(width)` 在 `baseline`/`x86_64_v2`/`baseline+avx2+popcnt` 泄漏 `tzcntq`（`bmi`）；在无 BMI 的 x86-64 目标上改用内联 `bsfq`（`x86_64_v3` 反汇编与压测版本逐字节一致），全四档通过严格审计。
4. **NaN 语义收敛与校验收紧**：`repairBlock` 在 `total != total` 后停止累加（首 NaN 优先并 quiet 化），使 `fixed8` 与 `lexicalMeans` 在 `-mcpu=baseline` 和 `-mcpu=native` 下的重放分歧从 **312 处降为 0**；`bench/comparison/lexical_verify.zig` 进一步收紧为仅 `token_len > 1` 放宽 NaN 对，单 token 行重新要求逐位相等。

## 3. 独立重算的四核性能证据（20 轮 × 3 进程 × 4 核 `6, 12, 18, 20`，每轮 500 µs）

原始样本 `summary.json`、`*.ndjson`、核占用日志、`nan_convergence.txt` 与四档 `isa_audit.json`
归档于 [lexical_fixed8_wide_x86.tar.gz](lexical_fixed8_wide_x86.tar.gz)。下表直接由主代理从
`results[].timings_ns` 按 `(case, cpu)` 独立重算（每组 60 份样本）：

### 3.1 同二进制 A/A 对照（`aa_20x3`，`cand` vs `cand`）
- 全部 5 形状 4 核 GM `old/next`：`1.000–1.002`（P 核 `0.999–1.001`，E 核 `0.999–1.003`，未改动 `ordinary` 对照 `0.998–1.002`），噪声底约 **±0.2%**。

### 3.2 A/B 对照（`ab_20x3`，干净 `0ed6629` vs 候选；外对照为 pinned Highway 6 模式 & Fearless 3 模式）

| case（width:tokens:rows） | 4 核 `HEAD/Cand` | P 核 `HEAD/Cand` | E 核 `HEAD/Cand` | `bestHW/old` | **`bestHW/Cand`**（P / E） | **`bestFS/Cand`** | `ord` A/A |
|---|---:|---:|---:|---:|---:|---:|---:|
| `8:3:32` | **1.201×** | 1.262× | 1.142× | 0.943× | **1.132×**（1.219 / 1.052） | **1.258×** | 0.998× |
| `8:8:64` | **1.139×** | 1.140× | 1.138× | 0.937× | **1.067×**（1.205 / 0.946） | **1.298×** | 0.997× |
| `4096:6:128` | **1.208×** | 1.244× | 1.173× | 1.008× | **1.218×**（1.273 / 1.165） | **1.259×** | 0.999× |
| `4096:11:128` | **1.269×** | 1.329× | 1.213× | 0.950× | **1.205×**（1.384 / 1.050） | **1.333×** | 1.000× |
| `4096:24:256` | **1.319×** | 1.417× | 1.228× | 0.971× | **1.282×**（1.532 / 1.072） | **1.424×** | 0.996× |

逐核 `HEAD/Cand`：`4096:6` `c6=1.144 c12=1.352 c18=1.176 c20=1.171`；`4096:11` `c6=1.259 c12=1.403 c18=1.212 c20=1.213`；`4096:24` `c6=1.380 c12=1.456 c18=1.229 c20=1.227`。此前的 E 核回归（`0.821×`）与 6-token 回归（`0.953×`）全部消除，宽行三档在 P 核与 E 核上均**双核领先最快 Highway 与 Fearless**。

## 4. 保留的负结果（不上线）

1. **v1 32 列 `vdivpd` 宽核**：P 核 `1.29–1.48×`，E 核 `4096:11` 回退至 `0.821×`（`0.710×` HW）、`4096:6` `0.953×` — 因 Gracemont FP 调度器堵塞与 4× YMM 溢出拒绝。
2. **传 `&totals` 给 `repairExact`**：溢出全部 8 个 YMM 累加器，E 核慢 +700 ns — 拒绝。
3. **`f32` `low16 ∈ {0x7fff, 0x8000, 0x8001}` 守卫**：精确 BF16 半步点在 26/128 趟上误触发冷路径，E 核相对 Highway 跌到 `0.86–0.92×` — 拒绝，改用 `f64` `low29` 守卫（热路径 0 误触发）。
4. **128 位收尾（`z32_128_min`）与 16/8 列 `vmulpd`**：分别使 P 核慢 7–10% 或双核略慢 — 拒绝。
5. **局限保留**：未进入宽核的中间窄宽 `9..31`（如 `16:6` `0.986×`、`24:11` `0.968×`）在 8-lane 路径上为 NaN 收敛检查支付约 1.4–3.2% 代价。

## 5. 验证门禁

1. **四档位真实 `iced_x86` ISA 审计**（`isa_audit.json`）：`baseline`（642 条）、`x86_64_v2`（615 条）、`baseline+avx2+popcnt`（574 条）、`x86_64_v3`（661 条，与压测版本逐字节一致）全部 **PASS**，负向 `v3-as-baseline` 自检 **按预期拒绝**。
2. **QEMU 保护页 + 全 65,536 BF16 位精确门禁**（`tests/lexical_wide.zig`，`x86_64-linux-musl`）：`qemu64`（`baseline`）、`Nehalem`（`x86_64_v2`）、`Haswell`（`x86_64_v3`）均 **5/5 通过**；`-fno-llvm` **5/5 通过**；独立模糊测试 8,108,032 列 0 差异。
3. **工程门禁**：`zig build test-lexical`、`zig build test-workloads`、`zig build bench-gate` 全部 **PASS**；`tests/workloads.zig` 新增 `fixed8` vs `lexicalMeans` 非有限输入逐位一致性单测。
