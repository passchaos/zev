# x86-64-v2 (SSSE3 + SSE4.2 + POPCNT) 128 位压缩/展开与 filterInto 优化证据

## 1. 背景与根因诊断

对 `4e509f4` 在 `-mcpu=x86_64_v2`（SSSE3 + SSE4.1 + SSE4.2 + POPCNT，无 AVX/AVX2）档位做三档反汇编扫描时发现：
- 原 `src/ops/compact_x86.zig`、`compact_word_x86.zig`、`compact_wide_x86.zig`、`expand_x86.zig`、`expand_word_x86.zig`、`expand_qword_x86.zig` 以及 `filter_bytes_x86.zig`、`filter_wide_x86.zig` 均以 `.avx2` 作为特性门控。
- 当编译目标为 `-mcpu=x86_64_v2` 时（即便硬件具备 128 位 `pshufb` 与硬件 `popcnt`），全部 10 种元素类型的 128 位 `Block.compress`、`Block.compressStore`、`Block.expand`、`Block.expandLoad` 以及 `z.filterInto` 全部退化为逐通道标量循环加栈临时缓冲区搬移（例如 `compress_u8x16` 高达 248 条指令 + 86 次栈访问，`expandLoad_u8x16` 252 条指令 + 94 次栈访问，`filterInto_u8` 384 条指令 + 150 次栈访问）。
- 此外，`src/ops/filter_bytes_x86.zig` 在冷尾路径直接调用 `@ctz`，在 `-mcpu=baseline+avx2+popcnt`（无 `.bmi`）档位下会被 LLVM lowering 为 `rep bsfl`（即 BMI1 `tzcntl`）。

## 2. 架构与实现设计

1. **`src/ops/compact_sse_x86.zig`（455 行，新增）**：
   - 门控条件：`builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm and featureSetHasAll(.{ .ssse3, .popcnt }) and !featureSetHas(.avx2)`，故对 `-mcpu=x86_64_v3` 与 `-mcpu=baseline` 机器码 **100% 零影响**。
   - **单次标量掩码物化 `scalarBits`**：通过内联汇编寄存器绑定将比较谓词向量的 `movmskps`/`movmskpd`/`pmovmskb`/`packsswb` 结果一次性固定到单个通用寄存器，避免 LLVM 在零检查、`popcnt` 与查表索引之间重复生成掩码提取序列。
   - **无分支、零栈 128 位寄存器 `compress` 与 `expand`**：
     - 复用 64B 对齐的 `qword2_compress_controls`、`dword4_shuf`、`compress8_controls`、`compact_bytes.permutations` + `permutations_hi` + `merge_16` 以及 `expand2_controls`、`expand4_controls`、`expand8_controls`、`register_groups`。
     - `expand` 通过 `shuffleFill16`（`pshufb(data ^ splat(fill), ctrl) ^ splat(fill)`）100% 保持 `-0.0`、qNaN、sNaN 等任意浮点位模式。
   - **严格精确前缀 `store`（`compressStore`）与 `load`（`expandLoad`）**：
     - 严格仅读写 `0..count` 个元素（`count == 0` 绝不解引用指针，无 `VPMASKMOV` 页边风险，天然通过 `PROT_NONE` 与 `PROT_READ` 只读后缀保护页）。
     - 16-lane 字节在 `count >= 8` 时通过 73 项满射表 `tail8_grouped_controls[c_lo * 8 + (count - 8)]` 直接从双半区压缩向量一步抽出末尾 8 字节 `[count-8..count)`，与首 8 字节重叠写出；`expandLoad` 在 `count >= 8` 时从 `[0..8)` 与 `[count-8..count)` 重叠读入双 `f64` 并经 `ranks[lo_bits]` + `suffix_ranks_hi8[hi_bits]` 一步复原。
2. **`src/ops/filter_sse_x86.zig`（589 行，新增）与 `src/ops/filter_bytes_x86.zig` 修正**：
   - 为 `-mcpu=x86_64_v2` 提供全 10 种元素类型（`N = 16 / @sizeOf(T)`）的 4×128 位批处理 `z.filterInto`：
     - 64B 全命中快路径（`maskBytes16 == all_bytes`）与 64B 全丢弃快跳（`skipDroppedBatches`）；
     - 高密度前瞻非掩码批写出 `filterBulkDense`（下一批命中数 `>= storeOverhang(T)` 时直接非掩码重叠写 `dst`）与低密度 4K 别名守卫 L1D 暂存池 `filterBulkSparse`（内联 SSE2 `copyExactStage` 零 PLT `memcpy` 调用）；
     - 尾块采用界内重叠对加载 `loadPair16`（`filterShortPair`），绝不越界读取或越界写出；
     - `ctzNonZero` 在 `!has_bmi` 时显式发射 `bsfl`，消除非 BMI 档位的 `tzcnt` 泄漏（同步合入 `src/ops/filter_bytes_x86.zig`）。
3. **测试模块化**：
   - 新增 `tests/compact/sse42_guard.zig`（241 行，由 `tests/guard_pages.zig` 引入），覆盖全 10 类型 128 位 `compressStore`/`expandLoad` 与 `filterInto` 的前后 `PROT_NONE`、宽裕 `PROT_READ` 只读后缀、空掩码 `PROT_NONE` 切片与容量受限续传。

## 3. 反汇编指令数对比与 `v3`/`baseline` 零回归核验

- **零回归确认**：
  - `baseline`（`-mcpu=baseline`）：82 个导出符号 JSON 摘要与指令序列 **100% 逐字节一致**。
  - `x86_64_v3`（`-mcpu=x86_64_v3`）：82 个导出符号指令数、栈访问数、外调数与指令序列 **100% 完全一致**。
- **`x86_64_v2`（`-mcpu=x86_64_v2 -OReleaseFast`）核心符号对比**：

| 符号 | HEAD 指令数 (栈 / 调用) | Candidate 指令数 (栈 / 调用) | 缩减幅度 |
|---|---:|---:|---:|
| `zev_compress_u8x16` | 248 (86 / 0) | **18** (3 / 0) | **-230 (13.78×)** |
| `zev_compress_pred_u8x16` | 242 (82 / 0) | **22** (3 / 0) | **-220 (11.00×)** |
| `zev_compress_u8x8` / `u16x8` | 115 / 118 (29–31 / 0) | **11** (2 / 0) | **10.45× / 10.73×** |
| `zev_compress_u32x4` / `f32x4` | 59 (13 / 0) | **10** (2 / 0) | **5.90×** |
| `zev_compress_u64x2` / `f64x2` | 39 / 36 (12 / 0) | **10** (2 / 0) | **3.90× / 3.60×** |
| `zev_compressStore_u8x16` | 250 (86 / 0) | **55** (8 / 0) | **4.55×** |
| `zev_compressStore_u16x8` | 115 (28 / 0) | **31** (6 / 0) | **3.71×** |
| `zev_compressStore_u32x4` / `f32x4` | 52 (7 / 0) | **25** (5 / 0) | **2.08×** |
| `zev_compressStore_u64x2` / `f64x2` | 29 (4 / 0) | **20** (4 / 0) | **1.45×** |
| `zev_expand_u8x16` / `i8x16` | 244 (97 / 0) | **22** (2 / 0) | **11.09×** |
| `zev_expand_u8x8` / `u16x8` | 118 / 116 (25–28 / 0) | **16** (2 / 0) | **7.38× / 7.25×** |
| `zev_expand_u32x4` / `f32x4` | 54 / 58 (13 / 0) | **15 / 14** (2 / 0) | **3.60× / 4.14×** |
| `zev_expand_u64x2` / `f64x2` | 24 / 30 (4 / 0) | **15 / 14** (2 / 0) | **1.60× / 2.14×** |
| `zev_expandLoad_u8x16` / `i8x16` | 252 (94 / 0) | **65** (4 / 0) | **3.88×** |
| `zev_expandLoad_u16x8` / `i16x8` | 110 (16 / 0) | **39** (4 / 0) | **2.82×** |
| `zev_expandLoad_u32x4` / `f32x4` | 54 (6 / 0) | **29 / 28** (4 / 0) | **1.86× / 1.93×** |
| `zev_expandLoad_u64x2` / `f64x2` | 29 (4 / 0) | **24 / 22** (4 / 0) | **1.21× / 1.32×** |
| `zev_filterInto_u8` / `i8` | 384 / 383 (150 / 0) | **297 / 284** (35 / 7) | **栈指令 150→35** |

## 4. 四核双序同 ELF `x86_64_v2` 实测对照（P 核 `6, 12` + E 核 `18, 20`）

同一 ELF 同时链接 HEAD（`4e509f4` `-mcpu=x86_64_v2`）、Candidate（`cand_a`/`cand_b` A/A 对照 `-mcpu=x86_64_v2`）以及 Pinned Highway（`cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，Clang 21 与 GCC 13 `-O3 -march=x86-64-v2 -DHWY_COMPILE_ONLY_STATIC`），依次绑定 4 核 `6, 12, 18, 20`，每核 3 进程 × 24 轮正反交替（共 1,188 行进程级汇总数据，详见 `sse42_compact_x86.tar.gz` 内 `bench_raw.csv`）。

### 4.1 块原语（24 单元：`compress` / `compressStore` / `expand` / `expandLoad`）

- **24 单元四核总几何均值**：
  - `HEAD / Candidate`：**3.1572×**
  - `bestHW_sse42 / Candidate`（取 Clang-21 与 GCC-13 Highway 各自单核最快者）：**1.6766×**
  - `A/A`（`cand_b / cand_a`）：几何均值 **1.0040×**（范围 `[0.9550×, 1.0535×]`）

| 原语 | 形状 | P 核 `HEAD/Cand` | E 核 `HEAD/Cand` | 4 核 `HEAD/Cand` | 4 核 `bestHW_sse42/Cand` | `ClangHW/Cand` | `GccHW/Cand` | A/A |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| `compress` | `u8x16` | 11.14× | 10.12× | **10.62×** | **5.43×** | 5.43× | 31.16× | 1.00× |
| `compress` | `u16x8` | 9.53× | 7.39× | **8.39×** | **1.10×** | 1.11× | 1.10× | 1.00× |
| `compress` | `u32x4` | 8.89× | 6.64× | **7.68×** | **0.85×** | 0.85× | 1.01× | 1.00× |
| `compress` | `f32x4` | 8.69× | 6.98× | **7.79×** | **0.90×** | 0.90× | 0.98× | 1.00× |
| `compress` | `u64x2` | 1.83× | 3.15× | **2.40×** | **1.88×** | 1.88× | 2.03× | 1.00× |
| `compress` | `f64x2` | 1.77× | 2.17× | **1.96×** | **1.40×** | 1.51× | 1.58× | 1.00× |
| `compressStore` | `u8x16` | 4.66× | 5.31× | **4.97×** | **4.55×** | 4.55× | 21.23× | 1.05× |
| `compressStore` | `u16x8` | 3.48× | 3.46× | **3.47×** | **3.20×** | 3.20× | 3.37× | 0.97× |
| `compressStore` | `u32x4` | 1.77× | 2.02× | **1.90×** | **1.97×** | 1.97× | 2.36× | 1.01× |
| `compressStore` | `f32x4` | 1.97× | 2.21× | **2.09×** | **2.05×** | 2.05× | 2.45× | 1.01× |
| `compressStore` | `u64x2` | 1.27× | 1.23× | **1.25×** | **2.30×** | 2.30× | 2.62× | 0.98× |
| `compressStore` | `f64x2` | 1.27× | 1.34× | **1.31×** | **1.86×** | 1.86× | 2.23× | 0.97× |
| `expand` | `u8x16` | 8.94× | 12.38× | **10.52×** | **1.48×** | 1.63× | 1.53× | 1.00× |
| `expand` | `u16x8` | 4.43× | 8.35× | **6.08×** | **1.27×** | 1.27× | 1.46× | 1.00× |
| `expand` | `u32x4` | 3.38× | 4.99× | **4.11×** | **2.85×** | 2.85× | 3.70× | 1.00× |
| `expand` | `f32x4` | 2.57× | 3.62× | **3.05×** | **2.58×** | 2.58× | 3.35× | 1.01× |
| `expand` | `u64x2` | 2.67× | 4.71× | **3.54×** | **1.99×** | 1.99× | 2.02× | 1.00× |
| `expand` | `f64x2` | 1.45× | 1.72× | **1.58×** | **1.70×** | 1.92× | 2.03× | 1.01× |
| `expandLoad` | `u8x16` | 5.91× | 5.80× | **5.86×** | **0.78×** | 0.83× | 0.79× | 1.01× |
| `expandLoad` | `u16x8` | 2.43× | 3.03× | **2.71×** | **0.69×** | 0.69× | 0.77× | 1.00× |
| `expandLoad` | `u32x4` | 1.55× | 1.70× | **1.62×** | **1.44×** | 1.44× | 1.86× | 0.95× |
| `expandLoad` | `f32x4` | 1.58× | 1.83× | **1.70×** | **1.57×** | 1.57× | 2.10× | 1.04× |
| `expandLoad` | `u64x2` | 1.17× | 1.50× | **1.32×** | **1.52×** | 1.52× | 1.56× | 1.04× |
| `expandLoad` | `f64x2` | 1.34× | 1.31× | **1.33×** | **0.94×** | 0.94× | 1.19× | 1.04× |

*注：Highway SSE4.2 的 `LoadExpand` 直接执行无条件 16B `LoadU`（会越界读取 `src[count..N]`，违反 Zev 的精确前缀 `PROT_NONE` 契约），而 Zev `expandLoad` 严格将读取范围限制在 `src[0..count]` 内；该契约差异及 `u32x4/f32x4 compress` 在 `MaskFromVec` 路径的微差作为已知负例保留记录。*

### 4.2 切片筛选 `z.filterInto`（75 单元：`u8, u16, u32, f32, u64` × `len={64, 1024, 4096}` × `density={0%, 10%, 50%, 90%, 100%}`）

- **75 单元四核总几何均值**：
  - `HEAD / Candidate`：**4.1250×**
  - `bestHW_sse42 / Candidate`：**1.4990×**
  - `A/A`（`cand_b / cand_a`）：几何均值 **1.0030×**

| 类型 | 15 单元 `HEAD / Cand` GM | 15 单元 `bestHW_sse42 / Cand` GM | `len=4096` (`0% / 10% / 50% / 90% / 100%`) `HEAD / Cand` | `len=4096` (`0% / 10% / 50% / 90% / 100%`) `bestHW_sse42 / Cand` |
|---|---:|---:|---:|---:|
| `u8` | **8.99×** | **1.59×** | `29.09× / 6.10× / 7.83× / 6.96× / 29.13×` | `5.51× / 1.13× / 1.09× / 1.09× / 4.67×` |
| `u16` | **5.39×** | **1.42×** | `13.82× / 4.11× / 6.07× / 4.85× / 11.84×` | `4.05× / 1.18× / 1.18× / 1.18× / 2.93×` |
| `u32` | **3.31×** | **1.46×** | `7.87× / 2.19× / 3.15× / 2.47× / 6.75×` | `4.06× / 1.06× / 1.03× / 1.05× / 2.93×` |
| `f32` | **2.99×** | **1.24×** | `6.36× / 2.12× / 2.96× / 2.55× / 5.84×` | `3.01× / 0.98× / 0.95× / 0.96× / 2.25×` |
| `u64` | **2.49×** | **1.85×** | `4.91× / 1.72× / 1.94× / 2.03× / 3.98×` | `4.15× / 1.29× / 1.25× / 1.34× / 2.57×` |

## 5. 四档位严格 ISA 审计与 QEMU 保护页验证

1. **`isa_audit.x86.verify` 四档位严格审计**（见 `sse42_compact_x86.tar.gz` 内 `isa_audit.json`）：
   - `baseline`：**PASS**（98 函数，14,268 条指令，仅 `['cmov', 'nopl', 'sse', 'sse2']`，零 SSSE3/SSE4/POPCNT）。
   - `x86_64_v2`：**PASS**（156 函数，19,178 条指令，仅 `['cmov', 'nopl', 'popcnt', 'sse', 'sse2', 'sse3', 'sse4_1', 'sse4_2', 'ssse3']`，零 AVX/AVX2/BMI/`tzcnt`）。
   - `baseline+avx2+popcnt`：**PASS**（164 函数，21,586 条指令，仅 `['avx', 'avx2', 'cmov', 'nopl', 'popcnt']`，零 BMI/`tzcnt`/FMA）。
   - `x86_64_v3`：**PASS**（164 函数，21,100 条指令，仅 `['avx', 'avx2', 'bmi', 'bmi2', 'cmov', 'nopl', 'popcnt']`）。
   - 跨档位负向交叉验证（`x86_64_v2` 审 `baseline`、`baseline+avx2+popcnt` 审 `x86_64_v2`、`x86_64_v3` 审 `baseline+avx2+popcnt`）全部按预期拒绝（`REJECTED_AS_EXPECTED`）。
2. **QEMU 8.2.2 多微架构保护页验证**（`tests/guard_pages.zig` 含 `tests/compact/sse42_guard.zig`）：
   - `-mcpu=x86_64_v3` on `-cpu Haswell`：**44/44 通过**
   - `-mcpu=x86_64_v2` on `-cpu Nehalem` & `-cpu Haswell`：**42/42 通过**（2 项 AVX2 专属跳过）
   - `-mcpu=baseline` on `-cpu qemu64` & `-cpu Haswell`：**42/42 通过**（2 项 AVX2 专属跳过）
