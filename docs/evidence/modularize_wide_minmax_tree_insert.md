# 四大核心 SIMD 模块结构拆分与四档位 64,014 条指令 100% 逐字节等价证明

## 1. 背景与模块化目标

按仓库 `AGENTS.md`「避免单个文件持续膨胀、按稳定职责和依赖方向拆分内聚模块、保持清晰公共边界与可独立验证性」的要求，同时吸取早期 `F5`（盲目重构引发 `10/60` 性能退化）的教训，对仓库剩余最大的 4 个实现文件（`793..666` 行）做无环职责拆分，并建立自动化**四档位逐指令与 `.rodata` 逐字节等价门禁**。

## 2. 模块拆分结果（全部 11 个文件 `124..425` 行，消除双向循环依赖）

| 子系统 | 文件 | 行数 | 稳定职责与单向依赖 |
|---|---|---:|---|
| 宽元素 `filterInto` | `src/ops/filter_wide_x86.zig` | `793 → 124` | 公共门面（`supported`/`filter`）、空目标快退、全选直通与全零跳批 |
| 宽元素 `filterInto` | `src/ops/filter_wide_prim_x86.zig`（新） | `322` | 底层掩码提取、`dword`/`qword` 压缩控制表与精确前缀拷贝 |
| 宽元素 `filterInto` | `src/ops/filter_wide_tails_x86.zig`（新） | `363` | 严格界内子向量尾块、单向量收尾与部分容量精确停机 |
| 宽元素 `filterInto` | `src/ops/filter_wide_bulk_x86.zig` | `424 → 425` | 长序列前瞻致密与 L1D 稀疏批量引擎（解除与门面的双向循环引用） |
| 整数极值 `minMaxInt` | `src/reduce/minmax_x86.zig` | `705 → 362` | 公共门面 + 8/16/32 位 SSE2/SSE4.1/AVX2 窄类型内核 |
| 整数极值 `minMaxInt` | `src/reduce/minmax_qword_x86.zig`（新） | `361` | 64 位 `u64`/`i64` 内核及共享短切片与横向归约辅助 |
| 精确配对浮点树 | `src/reduce/float_tree.zig` | `688 → 382` | 公共入口、`0..8` 零栈寄存器树、128/256 位配对原语与可移植回退 |
| 精确配对浮点树 | `src/reduce/float_tree_fold.zig`（新） | `349` | `16..256` 2 的幂子树块、右向左 `-0.0` 折叠与二进制进位栈引擎 |
| 位置插入与写入 | `src/ops/insert_x86.zig` | `666 → 220` | 公共门面 + SSE2/SSSE3/AVX2 寄存器 `insertAndShiftRight` |
| 位置插入与写入 | `src/ops/insert_store_x86.zig`（新） | `146` | 精确 `N+1` 内存 `storeWithInsert` 写出器与端点常量特化 |
| 位置插入与写入 | `src/ops/insert_tables_x86.zig`（新） | `333` | 编译期置换控制表与 SSE2 XOR-blend 表生成器 |

## 3. 四档位逐指令与 `.rodata` 100% 等价验证（`check_disasm_equiv.py`）

主代理在主工作区对干净 `ec591a0` 归档树与重构后工作树独立重跑 119 个导出探针（覆盖全 8 宽类型 `filterInto`、全 8 整数类型 `minMaxInt`、`f32`/`f64` `sumTree`、多宽度 `insertAndShiftRight`/`storeWithInsert`）：

- `baseline`：119 导出 + 38 内部函数 = **157 函数 / 14,866 条指令 / 155 处 `.rodata` 引用 — 0 差异**
- `x86_64_v2`：119 导出 + 40 内部函数 = **159 函数 / 12,666 条指令 / 154 处 `.rodata` 引用 — 0 差异**
- `baseline+avx2+popcnt`：119 导出 + 51 内部函数 = **170 函数 / 18,308 条指令 / 226 处 `.rodata` 引用 — 0 差异**
- `x86_64_v3`：119 导出 + 51 内部函数 = **170 函数 / 18,174 条指令 / 227 处 `.rodata` 引用 — 0 差异**
- 合计：**656 个函数、64,014 条指令、762 处 `.rodata` 常量表引用在操作码、寄存器、偏移与查找表字节上 100% 一致**。

## 4. 四核同 ELF 实测复核与门禁

1. **四核同 ELF 复核**（768 原始轮次，P 核 `6, 12` + E 核 `18, 20`，正反双序 × 12 轮）：整体 4 核 GM `old/cand = 0.9957×`（同二进制 A/A 对照 `GM = 0.9996×`），8 个代表性内核全部处于 `0.988–1.000×` 测量噪声带内。
2. **单测、跨平台与保护页门禁**：`src/core_tests.zig` 在 `baseline`（174+2）、`x86_64_v2`（174+2）、`x86_64_v3`（176/176）与 `-fno-llvm`（172+4）全通过；QEMU `guard_pages.zig` 在 `qemu64`（48+2）、`Nehalem`（48+2）、`Haswell`（50/50）全通过；`zig build check-cross` 与四档位 `iced_x86` ISA 审计全 **PASS**。

原始脚本、探针、等价报告与 CSV 归档于 [modularize_wide_minmax_tree_insert.tar.gz](modularize_wide_minmax_tree_insert.tar.gz)。
