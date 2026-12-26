# 第二轮大文件内聚模块化拆分与四档 190,998 条指令字节级等价验证

## 1. 拆分目标与无环依赖结构

遵循项目架构约束（避免单文件膨胀并保持单向稳定依赖边界），在不触碰任何外部公共 API 与编译期分派门槛的前提下，将 `src/` 中最大的 4 个非交错 x86-64 实现文件拆分为 9 个单向无环内聚子模块（`120–364` 行，同时消除原有 `bitmap_expand.zig <-> bitmap_sse_x86.zig` 与 `reduce.zig <-> int_tree_x86.zig / saturating_signed_x86.zig` 的循环 `@import`）：

| 原文件（拆分前行数） | 拆分后模块 | 行数 | 稳定职责与单向依赖边界 |
|---|---|---:|---|
| `src/ops/transform_x86.zig`（639） | `src/ops/transform_x86.zig` | 324 | 公共外观（`supported`/`map`/`zip`）、4 向量展开主循环与 64B 步幅 L2/L3 流式遍历 -> `transform_short_x86.zig` |
| | `src/ops/transform_short_x86.zig` | 324 | 无重叠 `<16B` 通道复制加载/写回原语与 `< N` `noinline` 短输入处理 |
| `src/bitmap_sse_x86.zig`（632） | `src/bitmap_sse_x86.zig` | 120 | 128 位 SSSE3+POPCNT 能力门控、非 BMI `bsf`、16B 向量填充与正/反向连续拷贝底座 |
| | `src/bitmap_sse_compress_x86.zig` | 250 | 正向 128 位位图压缩主循环与 8/16/32/64 位 `pshufb` 打包器（由 `bitmap_compress.zig` 177 行单向引用） |
| | `src/bitmap_sse_expand_x86.zig` | 287 | 反向 128 位位图展开主循环、后缀控制 LUT 与稀疏/分组展开器（由 `bitmap_expand.zig` 209 行注入 `Common` 单向引用） |
| `src/ops/filter_sse_x86.zig`（589） | `src/ops/filter_sse_x86.zig` | 237 | 公共外观（`supported`/`filter`）、全留/全弃批次筛查、前瞻稠密与别名安全稀疏批量引擎 -> `filter_sse_tails_x86.zig` |
| | `src/ops/filter_sse_tails_x86.zig` | 364 | 128 位掩码提取与批次打包、`pshufb` 压缩/暂存拷贝、`<16B` 短对尾块与容量受限收尾 |
| `src/reduce/int_tree_x86.zig`（548） | `src/reduce/int_tree_x86.zig` | 292 | 公共外观（`supported`/`sum`）、`0..8` 寄存器叶节点、`4..256` 子树归约、余数位折叠与有符号树 -> `int_tree_prim_x86.zig` |
| | `src/reduce/int_tree_prim_x86.zig` | 304 | 共享 SSE2/SSE4.1/SSE4.2/AVX2 有符号饱和向量原语、成对向量归约与安全扩宽长度（供 `int_tree_x86.zig` 与 `saturating_signed_x86.zig` 492 行共同单向依赖） |

Tarjan 强连通分量审计确认：上述全部模块所在子图 **0 个循环 `@import`**。

## 2. 四档位 126 个 C-ABI 导出探针反汇编、`.rodata` 与 `iced_x86` ISA 字节级等价门禁

对比拆分前 `HEAD = 6cf626b` 与拆分后主工作区，在 `baseline`、`x86_64_v2`、`baseline+avx2+popcnt`、`x86_64_v3` 四档位编译 126 个导出探针（覆盖全部 10 种类型 `u8..f64` 的 `z.map`、`z.zip`、`z.compressBitmapInto`、`z.expandBitmapInto`、`z.filterInto`，以及全部 38 对整数有符号饱和/无符号饱和/扩宽环绕的 `z.sumOrderedAs` 与 `z.sumTreeAs`，脚本与报告归档于 `modularize_transform_bitmap_filter_sse.tar.gz`）：

| CPU 档位 | 导出探针 + 可达私有辅助函数 | 逐指令验证总数 | `.rodata` 查找表字节比对 | 指令/寄存器/立即数/栈偏移差异 | `isa_audit.x86.verify`（含负向自检） |
|---|---:|---:|---:|---:|---|
| `baseline` | `126 + 78 = 204` | `49,649` | `984` 处 100% 逐字节相同 | **0** | **PASS**（去 `sse2` 负检拒绝） |
| `x86_64_v2` | `126 + 66 = 192` | `37,519` | `777` 处 100% 逐字节相同 | **0** | **PASS**（去 `ssse3` 负检拒绝） |
| `baseline+avx2+popcnt` | `126 + 117 = 243` | `51,492` | `1,373` 处 100% 逐字节相同 | **0** | **PASS**（去 `avx2` 负检拒绝） |
| `x86_64_v3` | `126 + 117 = 243` | `52,338` | `1,372` 处 100% 逐字节相同 | **0** | **PASS**（去 `avx2` 负检拒绝） |
| **四档合计** | **882 个函数** | **190,998 条指令** | **4,506 处 `.rodata` 引用** | **0（`rel_width_relaxations = 0`）** | **4/4 PASS** |

## 3. 全量构建、跨平台与 QEMU 保护页门禁

- `zig build test`、14 目标 `zig build check-cross`、`zig build bench-gate -j1` 全部 **exit 0**。
- `qemu-x86_64-static -s 32M` 下 `tests/guard_pages.zig` + `tests/reduce_guard_pages.zig`（`-OReleaseFast`）：`qemu64`（`48/50 + 5/5`）、`Nehalem`（`48/50 + 5/5`）、`Haswell`（`50/50 + 5/5`）全部 **0 失败**。
