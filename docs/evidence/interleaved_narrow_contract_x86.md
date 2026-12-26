# x86-64 交错饱和收窄与精确 U24 存储：同契约外对照与三通道/SSE2 融合升级

## 1. 背景与目标

`760b833`（[interleaved_narrow_sat_x86.md](interleaved_narrow_sat_x86.md)）把 2/4 通道 `storeInterleavedNarrowSat` 与 `storeU24Le` 融合成单趟内核，但当时留下三处明确缺口：

1. **外对照尚未同契约**：此前 Highway / Fearless 臂是用各自原语临时拼装的参考片段（`fs` 甚至回退到标量循环），不能作为「同契约超越 Highway / Fearless」的正式证据。
2. **三通道（RGB8 / RGB16）未融合**：`CH == 3` 仍走「先 `narrowSat`（含跨通道 `VPERMQ`）再 `storeInterleaved(3)`（`VPALIGNR` + `VPBLENDW` + 按位混合）」两阶段路径。
3. **`baseline`（纯 SSE2）存在标量与 GPR 落差**：`Block.narrowSat` 在部分 SSE2 组合上落回 `i128` 标量夹紧，`storeU24Le` 在无 SSSE3 时用 GPR 逐字拆分写回。

## 2. 模块化实现（单文件全部 `<= 393` 行）

| 文件 | 状态 | 行数 | 职责 |
|---|---|---:|---|
| `src/interleaved/narrow_x86.zig` | 修改 | 347 | 2/4 通道融合 `storeNarrowSat`（`32->8`、`32->16`、`16->8`）、共享夹紧/打包原语与统一分派 |
| `src/interleaved/narrow3_x86.zig` | 新增 | 339 | 3 通道（`RGB8`/`RGB16`）成对饱和打包 + 通道内 `(V)PSHUFB` + 纯整数域 `(V)POR` / `VEXTRACTI128` 精确写入 |
| `src/interleaved/u24_x86.zig` | 新增 | 80 | 精确 `3 * N` 字节小端 U24 写入（AVX2、SSSE3 及纯 SSE2 XMM 位打包 `storeU24Sse2`） |
| `src/ops/narrow_sat_x86.zig` | 修改 | 288 | `u16/i16/u32/i32 -> u8/i8/u16/i16` 全档位 `Block.narrowSat`（补齐纯 SSE2 向量化与 AVX2 `N>=16`/`N>=32`） |
| `src/ops/narrow_sat64_x86.zig` | 新增 | 142 | 64 位源整数（`u64/i64`）饱和窄化独立模块 |
| `tests/interleaved_guard_pages.zig` | 修改 | 393 | 扩展前导/尾随 `PROT_NONE` + 尾随 `PROT_READ` 保护页矩阵至全部 12 窄化对与 `vec_bytes = 128`（`N = 32`） |

## 3. 六臂同契约基准设置

全部 6 臂按档位一致的目标特征（`baseline` = `-march=x86-64`、`x86_64_v2` = `-march=x86-64-v2`、`x86_64_v3` = `-march=x86-64-v3`）编译并链接进**同一 ELF**（`bench_fwd` 与 `bench_rev`，入口 64B 对齐）：

- `head_a_`、`head_b_`：基于 `975c0f2` 的双副本对照（以更快的 `min(head_a, head_b)` 作为保守 HEAD 基线，同时量化代码布局噪声）。
- `cand_`：与 HEAD 共用同一份 `adapters/zev_arm.zig` 的候选实现。
- `hwy_clang_`（Clang 21.1.8）与 `hwy_gcc_`（GCC 13.3.0）：Google Highway `cf2ce3b1` 同契约实现（`OrderedDemote2To`、`ClampU32ToI32`、`StoreInterleaved2/3/4`、AVX2 128 位向量尾块及向量化 `StoreU24Impl`；取更快的 `min(hwy_clang, hwy_gcc)` 作为 `bestHW`）。
- `fs_`（Rust `1.95.0-nightly`）：`fearless_simd` `a0fac979` 同契约向量实现（`Level::baseline()` 静态解析至 `Avx2`/`Sse4_2`/`Sse2`，使用 `saturating_narrow`、`interleave`、`swizzle_dyn_within_blocks` RGB/U24 字节重排与 SSE2 `u64x2` U24 位打包）。
- 计时前对全部 19 个内核 × 6 臂 × 20 种长度（`0..259`）执行位精确校验及前导/尾随 `PROT_NONE` + `PROT_READ` 保护页检查（6 个二进制全部 `VERIFY_OK`）。源码与 24 份原始 CSV 归档于 `interleaved_narrow_contract_x86.tar.gz`。

## 4. 独立复算性能（40 单元 × 4 核 `6, 12, 18, 20` = 160 核单元/档位，正反双序几何均值）

| 档位 | vs 保守 HEAD `min(head_a, head_b)` | vs 最快 Highway `min(clang, gcc)` | vs Fearless SIMD | A/A `\|1 - head_a/head_b\|` 中位 |
|---|---|---|---|---:|
| **`x86_64_v3`** | **1.1693×**（P `1.1858×` / E `1.1530×`，`0/160 < 0.95×`） | **1.4504×**（P `1.3161×` / E `1.5984×`，**160/160 全胜**） | **1.7086×**（P `1.5397×` / E `1.8959×`，**160/160 全胜**） | `0.07%` |
| **`x86_64_v2`** | **1.0001×**（P `1.0008×` / E `0.9994×`） | **1.0595×**（P `1.0503×` / E `1.0689×`，107/160 胜） | **1.5021×**（P `1.4202×` / E `1.5887×`，**160/160 全胜**） | `0.07%` |
| **`baseline`** | **1.1838×**（P `1.1517×` / E `1.2169×`） | **1.1776×**（P `1.1707×` / E `1.1846×`，100/160 胜） | **1.6069×**（P `1.5635×` / E `1.6516×`，156/160 胜） | `0.11%` |

### 关键收益与反汇编归因

- **`x86_64_v3`（AVX2）160/160 全胜 Highway 与 Fearless**：`narrow_i32_u8_c2` **1.82–1.93× HEAD / 1.69–1.80× bestHW**、`narrow_u32_u8_c2` **1.54–1.55× HEAD / 1.83–1.87× bestHW**、`narrow_i32_u8_c3` **1.41–1.54× HEAD / 1.30–1.45× bestHW**、`narrow_u16_u8_c3` **1.41–1.43× HEAD / 1.36–1.38× bestHW**、`narrow_i16_u8_c3` **1.48–1.50× HEAD / 1.47–1.48× bestHW**、`narrow_{i32_i16,u32_u16}_c4` **1.15–1.27× HEAD / 1.17–1.29× bestHW**；最慢单核对 `bestHW` 亦达 `1.007×`（`u24_f259` P6）。
- **`baseline`（SSE2）消除标量与 GPR 落差**：`narrow_i32_u8_c3` **3.70–3.82× HEAD / 1.36× bestHW**、`narrow_i32_i16_c3` **3.26–3.31× HEAD**、`narrow_i16_u8_c3` **1.93–1.95× HEAD / 1.42–1.43× bestHW**、XMM `storeU24Sse2` **1.14–1.17× HEAD / 1.14–1.18× bestHW / 2.25–2.29× Fearless**。
- **传统 SSE 档位 `c2` 对齐抖动归因与负向实验记录**：
  1. `llvm-objdump` 逐指令核对确认，`x86_64_v2` 与 `baseline` 上出现 `<0.95×` 波动的 `c2` 单元（如 `u16_u8_c2`、`i32_i16_c2`、`i16_u8_c2`）其主循环向量指令与 HEAD 完全一致（差异仅在尾部分支或 32B 解码窗口偏移，A/A 本身在 E 核亦有最高 `22–61%` 的同源抖动），**所有主循环机器码发生实质变更的内核在三档位 0 个 `< 0.95×`**。
  2. **保留负结果 A**：AVX2 `store4x32To8`（`c4` `f1024`）把前置 `0x7fffffff` 夹紧改为 `packssdw` 后单次 `0x01ff` 夹紧虽在 P 核快 `+14%`，但在 Gracemont E 核因 80 KB 工作集超出 32 KB L1D 且触发跨平面加载前移而退化至 `0.81–0.83×`；已在 `c4` 与 128 位 `c2` 回退，仅在四核全胜的 AVX2 `c2/c3` 与 128 位 `c3/c4` 保留。
  3. **保留负结果 B**：非 VEX 双操作数 `x86_64_v2` 的三通道 `pshufb` 融合在无需省去 `u32` 预夹紧的对上会引入 4–5 条额外 `movdqa` 拷贝，E 核退化 `8–19%`；因此严格门控为 `has_avx2` 全开 + `has_ssse3 and T == u32 and tb == 8`。
  4. **消除浮点域跨越**：显式使用整数域 `(v)por` 与 `vextracti128` 替代 Zig 默认生成的 `vorps`/`vextractf128`，消除 `vpshufb` 后的域跨越旁路停顿（`v3` `i32_i16_c3` 由 `0.996×` 升至 `1.148× HEAD / 1.359× bestHW`）。

## 5. 主工作区独立门禁复核

1. **单元与全量构建测试**：`core_tests.zig` 在 `baseline`/`x86_64_v2` 通过 `174 passed; 2 skipped`、在 `x86_64_v3` 通过 `176/176`、在 `-fno-llvm` 通过 `172 passed; 4 skipped`；`zig build test` 与 `zig build check-cross` 均 **exit 0**。
2. **QEMU 8.2.2 保护页验证**：`tests/interleaved_guard_pages.zig` 在 `-cpu qemu64`/`Nehalem`/`Haswell` 三档全部 **2/2 通过**；全套 `tests/guard_pages.zig` 在 `Haswell` **50/50 通过**、在 `qemu64` 与 `Nehalem` **48 passed; 2 skipped**。
3. **四档位全函数 `iced_x86` 严格 ISA 审计**：
   - 271 个叶子导出（`verify/isa_fixture.zig`）：`baseline` 12,444 条、`x86_64_v2` 9,159 条、`baseline+avx2+popcnt` 6,637 条、`x86_64_v3` 6,632 条指令 —— **四档全 PASS，`calls=0`，非 BMI 档 `tzcnt=0`**。
   - 19 个同契约行级导出（`adapters/zev_arm.zig`）：`baseline` 2,988 条、`x86_64_v2` 2,197 条、`baseline+avx2+popcnt` 2,345 条、`x86_64_v3` 3,062 条指令 —— **四档全 PASS，`calls=0`，非 BMI 档 `tzcnt=0`**；负向跨档自检按预期拒绝。
