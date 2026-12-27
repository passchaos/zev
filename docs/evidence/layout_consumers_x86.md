# x86-64 布局消费示例（`swapRgba` / `swapRgb` / `stereo`）三档位同契约六臂对照与优化

## 1. 背景与优化设计

既有 [interleaved.md](interleaved.md) 仅在 Apple AArch64 上比较了 `swapRgba`，`docs/current_gaps.md` 仍记录“RGB/立体声吞吐待测”。本轮在 `examples/interleaved.zig`（433 行）完成 x86-64（`baseline` SSE2、`x86_64_v2` SSSE3/SSE4.2、`x86_64_v3` AVX2）三项公开布局消费示例的架构级优化，并在 `tools/benchmark_interleaved.py`（134 行）补齐 x86-64 宿主测量支持（冻结 AArch64 `zig build test-interleaved-evidence` 6,600 份样本 100% 保持通过）：

1. **`swapRgba`（RGBA <-> BGRA，独立与原地）**：
   - AVX2（`x86_64_v3`）升级至 32B 向量（`VPSHUFB`），采用 4 路展开（AVX2 `128B/iter`、SSE2/SSSE3 `64B/iter`）**4 次预加载再 4 次连续写出**主循环（消除原地覆写时的内存消歧停顿），`bytes >= 64` 直入热循环；
   - 以精确无重叠二的幂级联尾部（`64B -> 32B -> 16B -> 8B -> 4B`）替代首尾重叠写回，彻底消除原地重复调用 `len = 60, 68, 252, 260` 时的 x86 Store-to-Load Forwarding（STLF）停顿，且 `< 32B` 路径零 `vzeroupper` 开销。
2. **`swapRgb`（24-bit RGB <-> BGR，独立与原地）**：
   - 新增 `swapRgbX86` 直接 48 字节（`3 × 16B`，2 路展开 `96B/iter`）寄存器字节置换内核：SSSE3/AVX2 下用 `pshufb` + `pblendw` + `por` 直接就地交换 R/B 字节而免去完整的三平面解交错+重交错；`baseline` SSE2 下用 `psrldq`/`pslldq` + `pand`/`por` 字节移位掩码完成 48B 变换，配无重叠 `48B -> 24B -> 12B -> 3B` 尾部。
   - **保留的微架构负结果**：实测 256 位跨通道 `swapRgb96`（`vinserti128` + `vperm2i128` + `vpblendvb`）因跨 128b lane 重排微操作在 Gracemont E 核 `64 KiB / 1 MiB` 退化至 `0.59×`，故选用双核群均优的 `2 × 48B` XMM 方案。
3. **`stereo`（双单声道 `f32` -> 立体声交错 `f32`）**：
   - 新增 AVX2 256 位 `storeStereo8`（每轮 `2 × 8` 帧 = `128B` 输出，`vunpcklps`/`vunpckhps` + 双 128B 存储），`< 8` 帧保持纯 XMM/GPR 路径避免短帧 `vzeroupper`。

## 2. 六臂同 ELF 四核正反双序实测汇总（原始 12 份分核 CSV 归档于 `layout_consumers_x86.tar.gz`）

对标同契约 Google Highway `cf2ce3b1`（取 Clang-21 与 GCC-13 `-O3 -DHWY_COMPILE_ONLY_STATIC=1` 逐点最快 `bestHW`）、`fearless_simd` `a0fac979`（`rustc 1.94 -O -C codegen-units=1`，含专用 48B `concat_swizzle_dyn` / SSE2 移位掩码 RGB 实现）及双份拆分前基线 `min(head_a, head_b)`。绑定 P 核 `6, 12` + Gracemont E 核 `18, 20`，5 项工作负载 × 10 个非零长度（`3/4B .. 1 MiB`）× 4 核 = 每档 `200` 个（单元×核）中位数（A/A 中位漂移 `0.23%–0.32%`）：

| CPU 档位 | 指标范围 | 四核总 GM（vs `HEAD` / `bestHW` / `Fearless`） | P 核 GM（`6, 12`） | E 核 GM（`18, 20`） |
|---|---|---|---|---|
| **`x86_64_v3`（AVX2）** | **全部 5 项负载（200 单元）** | **1.6076× / 1.3663×（170/200 胜）/ 1.3074×（176/200 胜）** | **1.5601× / 1.3014× / 1.2546×** | **1.6566× / 1.4344× / 1.3625×** |
| | `swapRgba_disjoint` | **1.217× / 1.150× / 1.177×** | 1.173× / 1.166× / 1.164× | 1.263× / 1.135× / 1.190× |
| | `swapRgba_inplace` | **1.285× / 1.585× / 1.672×** | 1.158× / 1.162× / 1.192× | **1.427× / 2.162× / 2.344×** |
| | `swapRgb_disjoint` | **2.418× / 1.509× / 1.155×** | 2.093× / 1.441× / 1.215× | **2.793× / 1.580× / 1.097×** |
| | `swapRgb_inplace` | **2.420× / 1.540× / 1.161×** | **2.542× / 1.738× / 1.248×** | 2.303× / 1.364× / 1.081× |
| | `stereo_disjoint` | **1.173× / 1.124× / 1.448×** | 1.279× / 1.101× / 1.477× | 1.076× / 1.148× / 1.419× |
| **`x86_64_v2`（SSSE3/SSE4.2）** | **全部 5 项负载（200 单元）** | **1.3375× / 1.3522×（175/200 胜）/ 1.3350×（175/200 胜）** | **1.3646× / 1.2995× / 1.2256×** | **1.3108× / 1.4070× / 1.4541×** |
| **`baseline`（纯 SSE2）** | **全部 5 项负载（200 单元）** | **1.6871× / 1.8806×（188/200 胜）/ 1.2519×（146/200 胜）** | **1.9090× / 2.0929× / 1.1143×** | **1.4910× / 1.6898× / 1.4064×** |

- 在 `x86_64_v3` 上，**全部 5 项负载在 P 核与 E 核两类核心的分类几何均值 100% 同时超越 `HEAD`、最快 Clang/GCC Highway 与 `fearless_simd`**（其中 4 KiB `swapRgb` 达 `1.77–2.19×` Highway，4 KiB 原地 `swapRgba` 在 E 核达 `3.05×` Highway/Fearless，64 KiB `stereo` 在 P 核达 `2.18× HEAD / 2.12× Fearless`）；在 `baseline` 纯 SSE2 上，`swapRgb` 达 **3.16×/2.54× HEAD** 与 **3.79×/3.27× Highway**。

## 3. 四档位严格 `iced_x86` ISA 审计与三档 QEMU 保护页验证

1. **四档位真实 `isa_audit.x86.verify`（`cand_swapRgba` / `cand_swapRgb` / `cand_stereo`，`allow_xgetbv = false`）**：
   - `baseline`：`597` 指令，`calls=0`、`tzcnt=0`、`lzcnt=0`（去 `sse2` 负检拒绝）— **PASS**；
   - `x86_64_v2`：`408` 指令，`calls=0`、`tzcnt=0`、`lzcnt=0`（去 `ssse3` 负检拒绝）— **PASS**；
   - `baseline+avx2+popcnt`：`447` 指令，`calls=0`、`tzcnt=0`、`lzcnt=0`（去 `avx2` 负检拒绝）— **PASS**；
   - `x86_64_v3`：`444` 指令，`calls=0`（去 `avx2` 负检拒绝）— **PASS**。
2. **QEMU 保护页（`tests/interleaved_examples.zig`，含前导/尾随 `PROT_NONE`、`0..3` 字节残帧及 `PROT_READ` 后缀）**：`-fllvm -ODebug` 与 `-OReleaseFast` 在 `-cpu qemu64`、`-cpu Nehalem`、`-cpu Haswell` 六组全部 **4/4 通过**；`zig build test`、`check-cross`、`test-interleaved-evidence`、`test-interleaved-codegen -Dtarget=aarch64-linux-musl` 与 113 项 Python 测试全部通过。
