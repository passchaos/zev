# 第四轮大文件内聚模块化拆分（`interleaved/x86_avx2` / `x86_sse`）与四档 35,145 条指令等价验证

## 1. 拆分目标与全仓 `< 500` 行达成

继前三轮模块化后，将 `src/` 中最后两个超过 500 行的非测试实现文件（`src/interleaved/x86_avx2.zig` 546 行与 `src/interleaved/x86_sse.zig` 530 行）按通道职责拆出专职 8 通道转置子模块（通过编译期 `Prim = @This()` 注入复用底层原语，0 循环 `@import`）。至此，**全仓 `src/` 所有非测试实现文件均已严格 `< 500` 行（当前最长 `492` 行）**：

| 原文件（拆分前行数） | 拆分后模块 | 行数 | 稳定职责与单向依赖边界 |
|---|---|---:|---|
| `src/interleaved/x86_avx2.zig`（546） | `src/interleaved/x86_avx2.zig` | 398 | 256 位 AVX2 原语、2/3/4 通道交错读写/打包/解包与公共外观（`load256`/`store256`/`unpack256`/`pack256`） -> `x86_avx2_c8.zig` |
| | `src/interleaved/x86_avx2_c8.zig` | 148 | 8 通道 256 位 AVX2 转置与交错读写内核 |
| `src/interleaved/x86_sse.zig`（530） | `src/interleaved/x86_sse.zig` | 403 | 128 位 SSE2/SSSE3/SSE4.1/VEX 原语、2/3/4 通道解包/打包与公共外观（`unpack128`/`pack128`） -> `x86_sse_c8.zig` |
| | `src/interleaved/x86_sse_c8.zig` | 128 | 8 通道 128 位转置内核 |

Tarjan 强连通分量审计确认：上述 4 个模块所在依赖子图 **0 个循环 `@import`**。

## 2. 四档位 192 个 C-ABI 交错读写/尾部探针字节级等价与 `iced_x86` ISA 门禁

对比拆分前 `HEAD = 111419e` 与拆分后主工作区，在 `baseline`、`x86_64_v2`、`baseline+avx2+popcnt`、`x86_64_v3` 四档位编译 192 个导出探针（覆盖 `u8/u16/u32/f32/u64/f64` × `128b/256b` × `2/3/4/8` 通道的 `loadInterleaved`、`storeInterleaved`、`Tail.loadInterleavedOr`、`Tail.storeInterleaved`，归档于 `modularize_interleaved_x86.tar.gz`）：

| CPU 档位 | 唯一探针函数 | 逐指令验证总数 | `.rodata` 查找表字节比对 | 指令/寄存器/立即数/栈偏移差异 | `isa_audit.x86.verify`（含负向自检） |
|---|---:|---:|---:|---:|---|
| `baseline` | `184` | `10,570` | `41` 处 100% 逐字节相同 | **0** | **PASS**（去 `sse2` 负检拒绝） |
| `x86_64_v2` | `184` | `9,865` | `52` 处 100% 逐字节相同 | **0** | **PASS**（去 `ssse3` 负检拒绝） |
| `baseline+avx2+popcnt` | `173` | `7,371` | `53` 处 100% 逐字节相同 | **0** | **PASS**（去 `avx2` 负检拒绝） |
| `x86_64_v3` | `173` | `7,339` | `53` 处 100% 逐字节相同 | **0** | **PASS**（去 `avx2` 负检拒绝） |
| **四档合计** | **714 个函数** | **35,145 条指令** | **199 处 `.rodata` 引用** | **0（`rel_width_relaxations = 0`）** | **4/4 PASS** |

## 3. 全量构建、跨平台与 QEMU 保护页门禁

- `zig build test`、14 目标 `zig build check-cross`、`zig build bench-gate -j1` 与 `zig build test-interleaved-codegen -Dtarget=aarch64-linux-musl` 全部 **exit 0**。
- `qemu-x86_64-static -s 32M` 下 `tests/interleaved_guard_pages.zig`（`-fllvm -OReleaseFast`）：`qemu64`、`Nehalem`、`Haswell` 三档全部 **2/2 通过**。
