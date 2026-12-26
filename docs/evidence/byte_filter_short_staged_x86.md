# x86-64 AVX2 字节 `filterInto` 短尾、受限容量与 L1D 暂存批量压缩

## 1. 背景与目标

在 `78e1d57`（[byte_filter_batch_boundaries.md](byte_filter_batch_boundaries.md)）之后，`z.filterInto(u8/i8)` 在 92 项 `vort92` 用例上整体领先 Clang/GCC Highway，但仍记录三处残余缺口：

- `short_limited_4..7`（4–7 字节、容量 `<= 1`）：`0.766–0.817×` Clang-21 Highway；
- `limited_v1`（`len = 1701, dst.len = 127`）：`0.824–0.833×` Clang-21 Highway；
- `none_kept`（`len = 16384`，全丢弃）：`0.941–0.945×` Clang-21 Highway；

同时在 5% / 50% 保留率的 16–64 KiB 混合流上，逐块可变长度尾写到非对齐 `dst` 存在明显分支误预测与 Store-to-Load Forwarding 停顿。

## 2. 模块化设计与关键根因修复（单文件全部 `<= 387` 行）

| 文件 | 状态 | 行数 | 职责 |
|---|---|---:|---|
| `src/ops/filter_bytes_x86.zig` | 修改 | 387 | 顶层 `filter` 单出口标签收敛、32/64/128B 与小容量快路径、64B 存储对齐 `filterLargeBatches`、纯叶子 `finishLongTail`、272B 栈 L1D 暂存批量压缩 `filterBulkStaged` |
| `src/ops/filter_bytes_short_x86.zig` | 新增 | 351 | `PackedFilterResult`、非 BMI `bsfl` 门控 `ctzNonZero`、`0..7B` `filterTiny`/`filterShortBytes`、`8..31B` `filterSub32Tail`、零 `PDEP` 8 字节组查表 `finishPartialMixedBlock`、64B 读对齐 `scanEmptyAligned` |

### 关键架构决策

1. **守住 LLVM `InlineCost` 悬崖（`algorithms.filterInto` 100% 内联，零 `sret` 外调）**：`src/algorithms.zig` 的 `pub fn filterInto` 未标 `inline`；一旦 `filter` 内语法 `call` 点过多触发 `CallPenalty = 25` 越过阈值，C-ABI 调用方会退化为 `sret` 栈写 + `callq` 外调（`0..7B` 立损 `1.5–2.5 ns`）。通过 `short_tail` / `long_tail` / `sub32_tail` / `small_cap` 单一汇合块确保每个尾辅助函数在 IR 中只实例化一次，且消除跨分支 YMM PHI 合并（`llvm-nm` 验证 `non_inlined_filterInto = 0`）。
2. **`short_limited_4..7` 去 `vpinsrd` + 容量 1 直扫**：4–7 字节用 GPR 双 `u32` 拼接并通过 `@Vector(2, u64){ pair64, pair64 }` 广播（严格保证传入 `predicate` 的全部 16 个 lane 均来自真实输入，通过 `-ODebug` QEMU 非零谓词断言），`dst.len <= 1` 直接以 `ctzNonZero` + `kept & (kept - 1)` 返回。
3. **`limited_v1` 128B 重叠前缀 + 零 `PDEP` 部分块收尾**：`src.len >= 128` 且 `64 < dst.len < 128` 时先检查首 128B 全选并以 4 次重叠 32B 存储直接写完；`finishPartialMixedBlock` 用 8 字节组 `compact_bytes.permutations` 替代微码化的 BMI2 `PDEP`（既消除 Gracemont E 核延迟，也使 `baseline+avx2+popcnt` 彻底零 BMI 指令）。
4. **`>= 2 KiB` 64B 缓存行对齐**：`scanEmptyAligned` 对全空扫描向下对齐 64B 读取；`filterLargeBatches` 在 `@min(src.len, dst.len) >= 2048` 时剥离首轮使后续 128B 写对齐 64B（避免 `128..513B` 短中段多跑一轮）。
5. **L1D 栈暂存批量混合压缩 `filterBulkStaged`**：在进入 `finishLongTail` 循环前检测连续两个非全满 32B 块且剩余 `>= 256B` 时切入 272B 栈暂存区（4×`u64` 无分支 `storeVec32Unmasked` 吸收 8B 尾部裕量，每满 224B 以 `copyExactFromStage` 精确刷入 `dst`，对 `dst[written..]` 零越界写），同时保持 `finishLongTail` 主循环零额外寄存器溢出以守住密集标点流 `lzfse_v1`。

## 3. 十臂同 ELF 四核正反双序独立复算（每核 40 轮中位数）

对照臂包含双副本 `head_a`/`head_b`（基于 `975c0f2`/`124fc8b`）、`cand`、Clang-21 Highway 三变体（`16`/`32`/`32s`，逐用例取最快为 `bestClangHW`）、GCC-13 Highway 三变体（逐用例取最快为 `bestGccHW`，六变体全取最快为 `best6HW`）及 `fearless_simd`（原始样本归档于 `byte_filter_short_staged_x86.tar.gz`）：

### 套件四核总几何均值（`6, 12` P 核 + `18, 20` Gracemont E 核）

| 套件 | vs `HEAD_avg`（保守 `min(ha,hb)`） | vs `bestClangHW`（三变体最快） | vs `best6HW`（Clang/GCC 六变体最快） | vs `bestGccHW` | vs `Fearless` |
|---|---|---|---|---|---|
| **`vort92`（92 项）** | **1.0171×**（静默窗 **1.0312×**，保守 `0.9837×`/`0.9938×`） | **1.2534×**（P `1.2885×` / E `1.2191×`） | **1.2359×** | **1.5842×** | **1.6110×**（静默窗 **1.7939×**） |
| **`matrix`（227 项）** | **1.1250×**（保守 **1.0952×**；静默窗 `1.1317×`/`1.1031×`） | **1.2947×**（P `1.3250×` / E `1.2651×`） | **1.2757×** | **1.5959×** | **1.7199×**（静默窗 **1.8931×**） |

### 原残余缺口与关键负载逐项复算（`final_core`，逐用例对三变体/六变体最快 Highway）

| 用例 | `HEAD_avg / cand` | 四核 `bestClangHW / cand` | P 核 `bestClangHW / cand` | 四核 `best6HW / cand` | 四核 `Fearless / cand` |
|---|---:|---:|---:|---:|---:|
| `short_limited_4` | **1.039×** | **1.170×** | **1.224×** | **1.131×** | **1.302×** |
| `short_limited_5` | **1.053×** | **1.154×** | **1.191×** | **1.121×** | **1.272×** |
| `short_limited_6` | **1.054×** | **1.169×** | **1.220×** | **1.127×** | **1.303×** |
| `short_limited_7` | **1.080×** | **1.180×** | **1.250×** | **1.141×** | **1.320×** |
| `limited_v1`（`1701B, cap=127`） | **1.915×** | **1.715×** | **1.872×** | **1.715×** | **2.132×** |
| `none_kept`（`16 KiB, cap=0`） | **1.033×** | **1.044×** | **1.096×** | **1.044×** | **1.223×** |
| `none_with_capacity`（`16 KiB`） | **1.016×** | **1.032×** | **1.069×** | **1.032×** | **1.748×** |
| `lzfse_v1`（`1701B`） | `0.982×` | **1.043×** | **1.081×** | **1.043×** | **1.408×** |
| `half_kept`（`16 KiB, 50%`） | **1.545×** | **2.214×** | **2.575×** | **2.214×** | **2.324×** |
| `all_kept`（`16 KiB, 100%`） | **1.106×** | **1.116×** | **1.183×** | **1.116×** | **1.352×** |
| `mat_bulk_d5_65536`（`64 KiB, 5%`） | **3.968×** | **2.054×** | **2.079×** | **2.054×** | **1.842×** |
| `mat_bulk_d50_65536`（`64 KiB, 50%`） | **2.311×** | **2.403×** | **2.729×** | **2.403×** | **2.304×** |
| `mat_bulk_d100_65536`（`64 KiB, 100%`） | **1.217×** | **1.197×** | **1.270×** | **1.196×** | **1.319×** |

同时保留真实边界局限不夸大：在 `vort92` 单用例级别，`drop_batch_tail_hit_zero`（`0.81–0.90×`）与 `all_255_capacity_191`（`0.87–0.94×`）仍略慢于 3 变体中专配该形态的 `bestClangHW`；`matrix` 中极小容量 `n15_c1` / `n31_c1` 因需精确定位下一命中索引以支持流式续传契约，仍有 `0.51–0.64×` 单点差距。

## 4. 主工作区独立门禁复核

1. **单元与全交叉构建**：`core_tests.zig` 在 `baseline`（`174 passed; 2 skipped`）、`x86_64_v2`（`174 passed; 2 skipped`）、`x86_64_v3`（`176/176`）、`baseline+avx2+popcnt`、`x86_64_v3 -ODebug` 与 `-fno-llvm`（`172 passed; 4 skipped`）全部通过；`zig build test`、`zig build check-cross`（14 目标）、`tools/check_compact_network_codegen.py` 与 `zig build test-kernels-audit` 全部 **exit 0**。
2. **QEMU 8.2.2 保护页与非零通道契约验证**：`tests/guard_pages.zig` 在 `-cpu qemu64`（`48+2`）、`Nehalem`（`48+2`）、`Haswell,-bmi1,-bmi2`（filter 8/8）及 `Haswell`（`ReleaseFast` 全量 `50/50` + `Debug` filter `8/8`）全部通过。
3. **四档位全函数 `iced_x86` 严格 ISA 审计**：
   - `baseline`：14 函数 / 3,681 指令，`bsf=28, tzcnt=0, pdep=0, non_inlined=0` —— **PASS**；
   - `x86_64_v2`：14 函数 / 3,013 指令，`bsf=26, tzcnt=0, pdep=0, non_inlined=0` —— **PASS**；
   - `baseline+avx2+popcnt`：17 函数 / 6,214 指令，**`bsf=126, tzcnt=0, pdep=0, non_inlined=0`** —— **PASS**；
   - `x86_64_v3`：17 函数 / 5,941 指令，`bsf=0, tzcnt=104, pdep=0, non_inlined=0` —— **PASS**；
   - 三组跨档负向自检全部按预期拒绝。
