# x86-64-v2 全 10 类型 128 位批量位图压缩/展开 (`compressBitmapInto` / `expandBitmapInto`) 与 AVX2 64 位审计证据

## 1. 背景与根因诊断

对 `936a6e3` 在 `-mcpu=x86_64_v2`（SSSE3 + SSE4.2 + POPCNT，无 AVX/AVX2）与 `-mcpu=x86_64_v3`（AVX2 + BMI2 + POPCNT）下的位图批量接口进行反汇编审计发现：
1. **`x86_64_v2` 全类型标量退化**：
   - 原 `bitmap_compress_narrow.supported(T)` 与 `compact_wide_x86.supported(T)` 均门控 `.avx2`，导致在 `-mcpu=x86_64_v2` 下 `z.compressBitmapInto` 对全部 10 种元素类型（`u8..f64`）生成的 `pshufb` 数量为 **0**，完全退化为逐位 `copySelected` 标量循环。
   - 原 `bitmap_expand.zig` 在尾循环固定实例化 `Block(T, .{ .fixed = 8 })`（对 32/64 位类型为 32B/64B，不满足 16B 的 `compact_sse_x86.supported`），导致 `u32/i32/f32/u64/i64/f64` 在 `x86_64_v2` 下的 `z.expandBitmapInto` 同样为 **0 条 `pshufb`**，而 `u8/i8/u16/i16` 也仅在尾循环执行 8-lane `expandLoad`，缺失无掩码批量后缀展开。
2. **`x86_64_v3` 64 位（`u64/i64/f64`）对齐与预取候选评估（负结论保留）**：
   - 在 `x86_64_v3` 上实测 `compressQwordsBulk`（64 位 `bits64` 统一检查 + 软件预取）与逆向 32B 对齐 `expandQwordsBulk` 发现：短/中长度（`len = 64..512`）出现 `0.84–0.96×`（压缩）与 `0.61–0.86×`（`len = 64` 展开，因额外分支阻碍 LLVM 对 `src.len == dst.len` 原位早退路径的 shrink-wrapping）退化；而保持 `x86_64_v3` 现有代码不变（0 指令差异）在混合密度下已领先 Google Highway **1.923×**（`compress u64` **1.802×**、`expand u64` **2.052×**）。遵循严格不退化原则，保留 `x86_64_v3` 机器码 100% 逐指令不变，并将该负结论与筛选 CSV 一并归档。

## 2. 架构与实现设计

1. **新增内聚模块 `src/bitmap_sse_x86.zig`（632 行）**：
   - 门控条件：`compact_sse.supported(T, 16 / @sizeOf(T))`（即 `x86_64` LLVM 后端、`ssse3 + popcnt` 且 `!avx2`），对 `x86_64_v3` 与 `baseline` 机器码 **100% 零改动**。
   - **前向批量压缩 `compressForward`**：
     - 非对齐起始位 `start != 0` 采用精确前缀 `compact_sse_x86.store`（8/16 位类型且 `src.len >= 8`）或 `copySelected` 剥离。
     - 主体区采用 64 位（8/16 位元素）与 32 位（全 10 种元素）位图字循环：全 0 字通过 `uniformEnd` 批量跳过，全 1 字通过 `copyRunForward`（`<= 512B` 内联 16B XMM 复制，`> 512B` `@memcpy`/`@memmove`）批量复制；混合掩码在保证 `dst.len - output >= count + overhang` 的前提下直接执行非掩码 16B XMM `pshufb` 压缩写（32/64 位类型在 `@popCount(bits) <= 4/8` 时走 `bsfl` 稀疏快路径），尾区回退精确前缀 `compact_sse_x86.store` 与 `copySelected`，绝不越界写 `PROT_READ` 后缀。
   - **逆向批量展开 `expandBackward` 与 `fillSlice`**：
     - `fillSlice` 对 16B XMM 广播向量施加内联汇编寄存器屏障，阻止 LLVM `LoopIdiomRecognize` 将短/中长度填充改写为 PLT `memset` 调用。
     - 主体区从 `src` 末尾加载 16B 窗口，经后缀对齐 `pshufb` + XOR-fill 共轭（8 位 `expandSuffixBytes16`、16 位 `expandSuffix8`、32 位 16 项 `expand4_suffix_controls`、64 位 4 项 `expand2_suffix_controls`）直接写出 16B XMM 向量（100% 保持 `-0.0`/qNaN/sNaN 位模式）；当 `input < 16 / @sizeOf(T)` 时无缝切换至精确前缀 `compact_sse_x86.load`，绝不向 `src.ptr` 之前欠载读取。
2. **扩展保护页测试（`tests/bitmap/large_guard.zig`、`tests/bitmap/readonly_suffix.zig`）**：
   - 将长位图前后 `PROT_NONE` 边界测试与宽裕 `PROT_READ` 只读目标后缀测试扩展至全部 10 种元素类型（`u8, i8, u16, i16, u32, i32, f32, u64, i64, f64`）。

## 3. 反汇编指令对比（`x86_64_v2` 全部 20 个导出内核）

| 符号 | HEAD 指令数 | HEAD `pshufb` | HEAD `popcnt` | CAND 指令数 | CAND `pshufb` | CAND `popcnt` |
|---|---:|---:|---:|---:|---:|---:|
| `bm_comp_u8` / `i8` | 165 | 0 | 2 | 718 | **17** | 13 |
| `bm_comp_u16` / `i16` | 166 | 0 | 2 | 619 | **15** | 17 |
| `bm_comp_u32` / `i32` / `f32` | 166 | 0 | 2 | 453–454 | **10** | 12 |
| `bm_comp_u64` / `i64` / `f64` | 166 | 0 | 2 | 571 | **20** | 22 |
| `bm_exp_u8` / `i8` | 290 | 1 | 2 | 1044 | **15** | 11 |
| `bm_exp_u16` / `i16` | 306 | 1 | 2 | 1140 | **14** | 15 |
| `bm_exp_u32` / `i32` / `f32` | 276–277 | 0 | 1 | 1067–1098 | **12** | 15 |
| `bm_exp_u64` / `i64` / `f64` | 276–277 | 0 | 1 | 1256–1271 | **24** | 29 |

`x86_64_v3`（`zev_head_v3.o` vs `zev_cand_v3.o`）与 `baseline` 反汇编差异均为 **0 行**。

## 4. 四核双序同 ELF 实测对照（P 核 `6, 12` + E 核 `18, 20`，192,000 行原始样本）

同一 ELF 链接 `zev_head`、`zev_cand_aa`（A/A 对照）、`zev_cand`、`hwy_clang`（Clang 21.1.8，Pinned Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`）与 `hwy_gcc`（GCC 13.3.0），在同契约（含位图人口数校验、分离与原位 `dst == src`、偏移 `offset = 3`、长度 `64, 512, 4096, 65536`、密度 `0%, 10%, 50%, 90%, 100%`）下绑定四核 `6, 12, 18, 20` 各跑 24 轮正反交替（8 份全量 CSV / 192,000 行样本独立重算）：

### 4.1 `x86_64_v2` 混合密度（`10%, 50%, 90%`）与全密度（`0%..100%`）四核汇总

| 操作 | 类型 | 混合 `HEAD/Cand` (4C) | 混合 P 核 / E 核 `HEAD/Cand` | 混合 `bestHW_v2/Cand` (4C) | 全密度 `HEAD/Cand` (4C) | 全密度 `bestHW_v2/Cand` (4C) | 混合 A/A |
|---|---|---:|---:|---:|---:|---:|---:|
| `compressBitmapInto` | `u8` | **4.433×** | `4.141× / 4.745×` | **1.717×** (`Clang 1.72×, GCC 11.88×`) | **2.510×** | **1.321×** | `0.997×` |
| `compressBitmapInto` | `u16` | **4.217×** | `3.996× / 4.451×` | **2.307×** (`Clang 2.44×, GCC 2.54×`) | **2.460×** | **1.569×** | `1.006×` |
| `compressBitmapInto` | `u32` | **2.607×** | `2.652× / 2.562×` | **1.688×** (`Clang 1.72×, GCC 1.95×`) | **1.824×** | **1.301×** | `0.989×` |
| `compressBitmapInto` | `u64` | **1.702×** | `1.680× / 1.725×` | **1.416×** (`Clang 1.46×, GCC 1.57×`) | **1.416×** | **1.173×** | `0.994×` |
| `expandBitmapInto` | `u8` | **2.809×** | `2.812× / 2.806×` | **2.138×** (`Clang 2.32×, GCC 2.14×`) | **1.876×** | **1.456×** | `1.003×` |
| `expandBitmapInto` | `u16` | **1.955×** | `1.922× / 1.989×` | **2.626×** (`Clang 2.74×, GCC 2.71×`) | **1.850×** | **1.737×** | `0.998×` |
| `expandBitmapInto` | `u32` | **3.550×** | `3.269× / 3.855×` | **2.459×** (`Clang 2.47×, GCC 2.96×`) | **2.396×** | **1.692×** | `0.996×` |
| `expandBitmapInto` | `u64` | **2.088×** | `1.902× / 2.293×` | **1.767×** (`Clang 1.77×, GCC 1.97×`) | **1.604×** | **1.401×** | `1.001×` |
| **总几何均值** | **全类型** | **2.761×** | **`2.656× / 2.870×`** | **1.974×** (`P 1.936× / E 2.014×`) | **1.954×** | **1.445×** | **`0.998×`** |

在 `len = 65536` 混合密度下，`x86_64_v2` 提速尤为显著：`compress u8` **10.68× HEAD / 2.25× bestHW**、`compress u16` **10.25× HEAD / 4.75× bestHW**、`expand u32` **9.25× HEAD / 3.69× bestHW**、`expand u8` **7.03× HEAD / 2.45× bestHW**、`expand u64` **4.71× HEAD / 2.35× bestHW**。

### 4.2 `x86_64_v3`（AVX2）64 位对照核验

| 子集 | 操作 | `AA/Cand` | `HEAD/Cand` (4C) | `HW_Clang/Cand` | `HW_GCC/Cand` | `bestHW_v3/Cand` |
|---|---|---:|---:|---:|---:|---:|
| 混合密度 (`10, 50, 90%`) | `compressBitmapInto u64` | `1.001×` | `0.997×` | `1.858×` | `1.956×` | **1.802×** |
| 混合密度 (`10, 50, 90%`) | `expandBitmapInto u64` | `1.002×` | `1.008×` | `2.220×` | `2.113×` | **2.052×** |
| **混合密度几何均值** | **`u64` 总计** | **`1.001×`** | **`1.002×`** | **`2.031×`** | **`2.033×`** | **1.923×** |
| 全密度 (`0..100%`) | **全密度 `u64` 总计** | **`1.002×`** | **`1.004×`** | **`1.467×`** | **`1.483×`** | **1.390×** |

## 5. 四档位严格 ISA 审计与 QEMU 保护页验证

1. **`isa_audit.x86.verify` 四档位严格审计**（见 `bitmap_sse_x86.tar.gz` 内 `isa_audit.json`）：
   - `baseline`（22 函数，4,870 条指令）：仅 `['cmov', 'nopl', 'sse', 'sse2']` — **PASS**。
   - `x86_64_v2`（16 函数，12,735 条指令）：仅 `['cmov', 'nopl', 'popcnt', 'sse', 'sse2', 'sse3', 'sse4_1', 'ssse3']`（零 AVX/AVX2、零 BMI/BMI2 `tzcnt`、零 `lzcnt`）— **PASS**。
   - `baseline+avx2+popcnt`（30 函数，15,028 条指令）：仅 `['avx', 'avx2', 'cmov', 'nopl', 'popcnt', 'sse']`（零 BMI/BMI2、`lzcnt`）— **PASS**。
   - `x86_64_v3`（30 函数，15,745 条指令）：仅 `['avx', 'avx2', 'bmi', 'bmi2', 'cmov', 'lzcnt', 'nopl', 'popcnt', 'sse']` — **PASS**。
   - 3 项跨档位负向检查全部按预期拒绝。
2. **QEMU 8.2.2 保护页验证**（含扩展至全 10 类型的 `tests/bitmap/large_guard.zig` 与 `tests/bitmap/readonly_suffix.zig`）：
   - `-mcpu=x86_64_v3` on `-cpu Haswell`：**46/46 全部通过**
   - `-mcpu=x86_64_v2` on `-cpu Nehalem`：**44/44 通过**（2 项 AVX2 专属跳过）
   - `-mcpu=baseline` on `-cpu qemu64`：**44/44 通过**（2 项 AVX2 专属跳过）
