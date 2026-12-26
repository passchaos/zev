# 交错存储的三路收窄饱和与 U24 精确写入

## 1. 起点：只有一条 32→8 四通道融合路径

`f3ca0ad` 的 `storeInterleavedNarrowSat` 只在 `(i32 → u8, N = 8, channels = 4, AVX2)` 一条组合上
融合；`storeU24Le` 只有 AVX2 `N = 8` 与 SSSE3 `N = 4` 两条。其余 24 对整数收窄 × 通道数
{2, 3, 4, 8} 全部落回「先 `narrowSat` 再 `storeInterleaved`」的两趟路径：先写满一整块
`N × channels` 个目标宽度的中间值，再读出重排，多一次寄存器和一次存储往返。

## 2. 实现

| 文件 | 行数 |
|---|---:|
| `src/interleaved/narrow_x86.zig`（新） | 413 |
| `src/interleaved.zig`（分派） | 379 |
| `src/interleaved/x86.zig` | 367 |
| `src/interleaved_tests.zig` | 530 |
| `tests/interleaved_guard_pages.zig` | 393 |

新增 4 通道 32→8 / 4 通道 16→8 / 2 通道 16→8 / 2 通道 32→16 的融合收窄-交错内核
（SSE2 / SSSE3 / AVX2 三档），以及 U24 的 AVX2 `N ≥ 8`、SSSE3 `N ≥ 4`、SSE2 GPR 打包
`N ≥ 4`、`N = 2`、`N = 1`。

**饱和精确性的来源**：无符号源在进入 `PACKSS*` / `PACKUS*` 之前先用 `pminub` 掩码预夹紧，
因此单条 pack 指令的符号/无符号行为差异不会泄漏到结果；所有交错都是 lane-local，
不需要 `vpermq` 重排。U24 严格只写 `3 × N` 字节。

原有 `mmap` / `mprotect` 单元测试从 `src/interleaved_tests.zig` **原样**移入
`tests/interleaved_guard_pages.zig`（该文件已挂到 `tests/guard_pages.zig`），
两个文件都控制在 600 行内且所有保护页测试集中一处，覆盖没有减少。

## 3. 独立复核（本文档作者在主工作区重跑，不采信子代理日志）

1. **补丁可应用性**：`git apply --check` 对 HEAD `06f44a3` 通过；应用到干净 `git archive` 树后
   `src/interleaved.zig` 379 行、`narrow_x86.zig` 413 行、`interleaved_tests.zig` 530 行、
   `tests/interleaved_guard_pages.zig` 393 行。
2. **单测**：`src/core_tests.zig` 在 `x86_64_v3` **170/170 通过**，在 `x86_64_v2` 与
   `baseline` 均 `168 passed; 2 skipped`（2 项 AVX2 专属）。`zig build test` **exit 0**。
3. **保护页**：`tests/interleaved_guard_pages.zig`（前导/尾随 `PROT_NONE` + `PROT_READ` 后缀）
   原生三档位 **2/2 通过**；`x86_64-linux-musl` 交叉构建后 QEMU `-cpu Haswell` / `Nehalem` /
   `qemu64` 亦各 **2/2 通过**。
4. **严格 ISA 审计（用真实 `isa_audit.x86.verify` + `iced_x86`，非子代理自制的特征表分类器）**：
   - `narrow_*` 20 个导出：`x86_64_v3` 563 条指令、`x86_64_v2` 1,007 条、`baseline` 1,287 条、
     `baseline+avx2+popcnt` 563 条 —— **四档全部 PASS，0 个 `call`（全为叶子）**。
   - `u24_*` 7 个导出：`x86_64_v3` 143 条、`x86_64_v2` 174 条、`baseline` 695 条、
     `baseline+avx2+popcnt` 143 条 —— **四档全部 PASS，0 个 `call`**。
   - 另外对 `tests/interleaved_codegen.zig` 的 21 个 `zev_*` 导出重跑同一审计：
     v3 417 条 / v2 485 条 / baseline 716 条指令，全部 PASS、0 `call`。
5. **测试覆盖核对**：`layout interleaved saturating narrow covers all 24 integer pairs,
   4 channel counts and 7 widths`（24 × 4 × 7 = 672 组）与
   `comptime evaluation matches runtime for every pair` 均在最终树内。

## 4. 性能（同一 ELF 链接 head 与候选，四核 × 正反双序，取中位数）

原始 24 份 CSV 在 `interleaved_narrow_sat_x86.tar.gz` 的 `results/` 下（每份 26 个单元，
列 `head_a_ns, head_b_ns, cand_ns, hwy_clang_ns, hwy_gcc_ns, fs_ns`）。
本文档的汇总**独立重算**，并把 `min(head_a, head_b)` 作为 head 基线（对候选更保守）：

| 档位 | 4 核 GM | P 核 | E 核 |
|---|---:|---:|---:|
| `x86_64_v3` | **1.496×** | 1.420× | 1.576× |
| `x86_64_v2` | **1.255×** | 1.268× | 1.241× |
| `baseline` | **1.251×** | 1.226× | 1.277× |

逐单元亮点（子代理记录，量级与上表一致）：`u16→u8 n8 c4` 11.3×（v3）/ 3.6×（v2）、
`u24_n32` 5.7×（v3）/ 3.3×（baseline）、`u24_n4` 5.1×（baseline）、
`i32→u8 n8 c4` 2.65×（v3）。残留小幅回退：baseline `i16→u8 n32 c4` 0.96×、
`i32→u8 n32 c4` 0.97×、v2 `u16→u8 n8 c2` 0.96×。

**A/A 对照的真实情况要说清**：624 个（单元 × 核 × 方向）样本里，
`|1 − head_a/head_b|` 中位数 **0.05%**，但最大到 **39%**，且有 29 个样本超过 5%——
集中在 E 核（cpu18/20）的少数单元。典型例子是 v2 `narrow_i32_i16_n8_c4`：
`head_a 36,255`、`head_b 29,048`、`cand 36,253`，即候选与 arm A 完全同速而 arm B 更快，
说明这类单元的差异来自代码布局而非候选本身。因此单单元比值不可单独引用，
只有跨 26 单元 × 4 核的几何均值可信。

## 5. 保留的负结果

1. **AVX2 三通道 `u16→u8 N = 32` 特化：实现后丢弃**。它需要在与可移植路径相同的 pack 之上
   再加三条 `VPERMQ` 次序修正，实测中性到更差；移除后 `c3` 单元回到 1.00× 持平，
   而 c2/c4 的收益全部保留。
2. **两通道融合路径以 SSSE3 为门槛**：没有字节 shuffle 时，单条 `PSHUFB` 交错会退化成
   半个交换加两次字解包，在 `baseline` 上实测 0.82–0.93×；仅此一道门槛就把 baseline
   几何均值从 1.242× 提到 1.267×。

## 6. 外对照状态（不夸大）

Highway / Fearless 两臂是**用其公开原语拼出的参考内核**，不是手工移植：Highway 没有
「饱和收窄 + 交错存储」的现成一步原语，`fearless_simd` 0.4.1 两者都没有，因此 `fs` 臂
是标量 Rust 循环。它们的逐单元比值在 0.03×–2.7× 之间大幅摆动，只能当上下文，
**不能作为「超越 Highway/Fearless」的证据**。要建立该结论，需要一个双方同契约的适配器，
这是下一步的工作。
