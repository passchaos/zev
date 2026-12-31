# AVX2 RGB8/RGB16 `loadInterleaved(3)` 大工作集非对齐负证据与 PMU 根因诊断

基线 `78e1d57`。针对 [rgb_load_x86.md](rgb_load_x86.md) 留下的 16,384–1,048,576 像素非对齐（`offset=1`）用例相对 Highway `cf2ce3b1` 的差距（RGB16 `65536 off=1` 为 `0.909–0.912×`，RGB8 `16384–262144 off=1` 为 `0.969–0.998×`），本轮在 i9-13900K 空闲 P 核（CPU 6）与 E 核（CPU 18）进行了全量 40 形状复现、三编译器反汇编（Zev / Clang 21 Highway / GCC 13 Highway）、Raptor Cove 硬件 PMU 采样与 15+ 组微架构实验，**明确结论：不修改 `src/interleaved/x86.zig`，在无状态单块 `D.loadInterleaved(3, src[0..3*N])` API 契约下，无法在不破坏 L1 行 1.07–1.34× 领先的前提下消除大工作集非对齐差距。**

## 硬件 PMU 根因证明（Raptor Cove CPU 6，`u16 n=65536 off=1`）

- Zev 解交错网络仅用 **9 条向量 ALU 指令**（204–216 B），比 Clang 21 Highway（15 条 `9×vpshufb + 6×vpxor`，309–313 B）少发射 **24% uops**（`910.8M` vs `1,197.1M`）。
- 正是这份更紧凑的后端发射让 Zev 在 L1 驻留行（640–3,840 px）达到 **1.07–1.34×**（Port 5/11 利用率 98.2%，4.87 vs 6.25 cyc/iter）。
- 但在 384 KiB 跨缓存行流（50% 读与 50% 写跨 64B 边界）上，乱序核心推进更深导致 Store Buffer 饱和并跑赢 L2 硬件预取器：
  - `resource_stalls.sb`：Zev **`412.7M`** vs Highway `271.9M`（**+52%**）；
  - `l2_rqsts.all_demand_data_rd`：Zev **`15.13M`** vs Highway `9.66M`（**+57%**），`l2_rqsts.all_hwpf` 降至 `46.96M`（**-11%**）。
- **守恒权衡实证**：
  - 单纯填充 ROB（`nop6`）无任何改善（`0.900×`）；
  - 任何增加后端节拍的手段（`sc3`/`m3f`/`sc6`、内存操作数折叠、延迟链）虽能把 `u16 65536 off=1` 拉升至 `0.992–1.086×`，但必然按比例拖垮 L1 行（`u16 640` 从 `1.284×` 跌至 `0.987×`，`u8 640` 跌至 `0.887×`）并退化 E 核；
  - 仅在调用方层面同时对 `src` 与三个目标平面 `dst` 施加 `prefetchw`（超出 `loadInterleaved(3)` 无 `dst`/无 `count` 的单块契约）时，`u16 65536 off=1` 才跃升至 **1.937× Highway**，确证瓶颈位于目标平面跨行写 RFO 而非解交错网络本身。
- 同步排查的 `vmovdqu`/`vlddqu`、16 档循环对齐、2× 展开、逆序读、6×16B 加载、仅 `src` 预取（`T0/T1/NTA`）、shuffle-first 与 Python 穷举 0/1-`vpblendvb` 解交错网络搜索全部给出明确负结果。

[完整负报告、三编译器反汇编、基线 40 形状汇总与 ISA 审计归档](archives.md) (`rgb_load_x86/large-unaligned-pmu-negative.tar.gz`)。
