# 第三轮大文件内聚模块化拆分（`count_wide_x86` / `bits_x86`）与四档 42,757 条指令等价验证

## 1. 拆分目标与无环依赖结构

继前两轮模块化后，将 `src/ops/` 中最后两个超过 500 行的非交错 x86-64 实现文件拆分为 4 个单向无环内聚子模块（全部 `233–310` 行，对外公共符号与导入路径 100% 保持不变）：

| 原文件（拆分前行数） | 拆分后模块 | 行数 | 稳定职责与单向依赖边界 |
|---|---|---:|---|
| `src/ops/count_wide_x86.zig`（542） | `src/ops/count_wide_x86.zig` | 270 | 公共外观（`supported`/`count`）、SSE2/AVX2 批量与成对主循环累加器 -> `count_wide_tails_x86.zig` |
| | `src/ops/count_wide_tails_x86.zig` | 290 | 掩码提取内建、`< N` 无重叠配对短计数与 SSE2/AVX2 水平归约尾部原语 |
| `src/ops/bits_x86.zig`（527） | `src/ops/bits_x86.zig` | 310 | 公共外观、能力门控（`supports*`）、`pairwiseWideningAdd`/`mulHighBytes`/`clz`/`ctz`/`popCount`/`byteSwap`/`saturatingAbs`/`bitReverse` -> `bits_shift_x86.zig` |
| | `src/ops/bits_shift_x86.zig` | 233 | 统一动态移位（`shiftLeft`/`shiftRight`）、循环移位（`rotateLeft`/`rotateRight`）与字节掩码查找表 |

Tarjan 强连通分量审计确认：上述 4 个模块所在依赖子图 **0 个循环 `@import`**。

## 2. 四档位 214 个 C-ABI 导出探针反汇编、`.rodata` 与 `iced_x86` ISA 字节级等价门禁

对比拆分前 `HEAD = feeaf2e` 与拆分后主工作区，在 `baseline`、`x86_64_v2`、`baseline+avx2+popcnt`、`x86_64_v3` 四档位编译 214 个导出探针（覆盖全部 8 种宽类型 `u16..f64` 的 `z.countIf` 及 `bits_x86` 全部 12 项位与算术原语，归档于 `modularize_count_wide_bits_x86.tar.gz`）：

| CPU 档位 | 唯一探针函数 + 私有辅助函数 | 逐指令验证总数 | `.rodata` 查找表字节比对 | 指令/寄存器/立即数/栈偏移差异 | `isa_audit.x86.verify`（含负向自检） |
|---|---:|---:|---:|---:|---|
| `baseline` | `155 + 10 = 165` | `12,484` | `650` 处 100% 逐字节相同 | **0** | **PASS**（去 `sse2` 负检拒绝） |
| `x86_64_v2` | `155 + 10 = 165` | `10,693` | `568` 处 100% 逐字节相同 | **0** | **PASS**（去 `ssse3` 负检拒绝） |
| `baseline+avx2+popcnt` | `155 + 10 = 165` | `9,651` | `441` 处 100% 逐字节相同 | **0** | **PASS**（去 `avx2` 负检拒绝） |
| `x86_64_v3` | `155 + 10 = 165` | `9,929` | `447` 处 100% 逐字节相同 | **0** | **PASS**（去 `avx2` 负检拒绝） |
| **四档合计** | **660 个函数** | **42,757 条指令** | **2,106 处 `.rodata` 引用** | **0（`rel_width_relaxations = 0`）** | **4/4 PASS** |

## 3. 全量构建、跨平台与 QEMU 保护页门禁

- `zig build test`、14 目标 `zig build check-cross`、`zig build bench-gate -j1` 全部 **exit 0**。
- `qemu-x86_64-static -s 32M` 下 `tests/guard_pages.zig`（`-fllvm -OReleaseFast`）：`qemu64`（`48/50`，2 项 AVX2 跳过）、`Nehalem`（`48/50`，2 项 AVX2 跳过）、`Haswell`（`50/50`）全部 **0 失败**。
