# 32 位与 64 位 AVX2 块压缩：严格 8B `LoadMaskBits` 同契约复测与两路优化

基线 `78e1d57`。本轮针对 [compress_dword_avx2.md](compress_dword_avx2.md) 中历史 Highway 位图包装器未满足 `LoadMaskBits` 8 字节可读前置条件的契约缺口，以及 [compress_qword_avx2/real-columns.md](compress_qword_avx2/real-columns.md) 此前处于 `NOTRUN` 状态的三列真实 Parquet 输入（`chicago -> cudf_fraction -> cudf_time`），建立了完整遵循双方公开契约的同 ELF 正/反双链接顺序四核基准（对每次 `hwy::LoadMaskBits` 均提供独立 8 字节可读对齐 `uint64_t` 掩码对象，同 ELF 纳入 Clang 21 与 GCC 13 构建的 pinned Highway `cf2ce3b1`），并落地两项简洁无退化优化：

## 优化改动（`src/ops/compact_wide_x86.zig` + `src/ops/compact_qword_x86.zig`）

1. **32 位寄存器压缩全宽 64B 对齐表（`compact_wide_x86.zig::compressDwords`）**：为 `compressDwords` 增设 64B 对齐的 8 KiB 全宽表 `dword_controls_wide: [256]Dwords` 并移除内联 `asm("")` 屏障，消除每块 Port 5 `VPMOVSXBD` 争用并释放 LLVM 循环 2× 展开；`storeDwords` 仍保留紧凑 2 KiB `dword_controls align(64)` 表，避免掩码写入循环的额外偏移与 L1D 压力。
2. **64 位两路重叠精确存储与去屏障寄存器压缩（`compact_qword_x86.zig`）**：
   - 将 `controls`/`store_controls` 对齐至 64B 并移除 `compressImpl` 的 `asm("")` 屏障，释放 LLVM 2× 展开；
   - 将 `storeImpl` 的 3–4 级条件分支精简为 `count >= 3` 单一两路分支：利用 `store_controls` 已有的 `[a,b,b,c]`（`count==3`）与 `[a,a,a,a]`（`count==1`）不变式，经 `@Vector(4, f64)` 位视图将 `{3,4}` 降为 `vmovups` + `vextractf128`（`dst + (count - 2)`），将 `{1,2}` 降为 `vmovlps` + `vmovhps`（`dst + (count - 1)`），彻底消除 `vpextrq` Port 5 跨越并维持严格 `dst[0..count]` 精确逐位写入。

## 独立从原始 CSV 重算结果（四核 6/12/18/20 × 正反链接顺序 × 3 进程 × 25 轮）

### 1. 冻结 64 位三列真实 Parquet（48 单元，21,600 原始样本，`chicago -> cudf_fraction -> cudf_time` 全行）

- 先行以普通 Python 与 `-O` 只读运行 `real-columns.tar.gz/scripts/verify.py`（69/69 SHA-256 与 3/3 列校验逐字节一致）。
- **A/A 校准（`cand_A / cand_B`）**：`[0.9885, 1.0250]`，GM **`1.0008`**。
- **总体**：`head_mask / cand` GM **`1.1479×`**（**0/48 单元退化**，全部 48/48 提升）；`min(hwy_clang, hwy_gcc) / Zev` 从 `78e1d57` 的 GM `1.3805×`（16/48 低于 `1.0×`）跃升至 GM **`1.5887×`（0/48 低于 `1.0×`，全胜）**：

| 真实列 | 操作 | P 核 (6,12) `minHW/cand` | E 核 (18,20) `minHW/cand` |
|---|---|---:|---:|
| `chicago`（10,000 行） | `exact`（`compressStoreMaskAvx2`） | **1.161–1.193×**（旧版 0.905–0.920×） | **1.183–1.200×**（旧版 0.965–0.984×） |
| `chicago`（10,000 行） | `register`（`compressMaskAvx2`） | **1.027–1.042×** | **2.027–2.032×** |
| `cudf_fraction`（1,000 行） | `exact` | **1.012–1.025×**（旧版 0.798–0.826×） | **1.679–1.700×**（旧版 1.297–1.309×） |
| `cudf_fraction`（1,000 行） | `register` | **1.708–1.736×** | **2.592–2.617×** |
| `cudf_time`（1,000 行） | `exact` | **1.009–1.058×**（旧版 0.808–0.828×） | **2.371–2.416×**（旧版 1.869–1.878×） |
| `cudf_time`（1,000 行） | `register` | **1.721–1.743×** | **2.651–2.673×** |

### 2. 严格 8B 契约 32 位全量块压缩（544 单元，204,000 原始样本）

- **A/A 校准（`cand_A / cand_B`）**：`[0.8996, 1.1329]`，GM **`0.9991`**。
- **总体**：`head / cand` GM **`1.0586×`**；`min(hwy_clang, hwy_gcc) / Zev` 从 GM `1.4426×`（12/544 低于 `1.0×`）升至 GM **`1.5277×`（6/544 低于 `1.0×`）**。
- `u32` P 核 `reg_pred` 全面翻正至 `1.011–1.332×`，E 核寄存器路径提升 `+13.8%` 至 `+22.4%`（`1.56–3.79×` Highway）；真实 32 位列 `chicago_i32`/`cudf_i16` 在 P 核分别达 `1.300–1.573×`、E 核 `2.015–2.914×`。

### 公开保留的负条件、验证与严格 ISA 审计

- **负例与权衡**：
  - 32 位 `i32 register predicate n=4096` 在 CPU 6（4K 堆地址别名的双布局 6/544 单元）仍为 `0.890–0.906×`（较旧版 `0.842×` 提升 `+5–6%`；同机 CPU 12 为 `1.116–1.145×`，E 核 `1.62–1.70×`）；反向链接 CPU 6 出现 2 项 `128` 块 `exact` 相对旧版低于 `0.97×`（`0.892×`/`0.941×`），其余 542 单元均未见退化。
  - 64 位合成全满 `full n=4096` 在 P 核因 2×16B 对 1×32B 写入存在 `0.957×` Highway 小幅权衡（E 核反向胜出 `1.78–1.83×`），而在三列真实 Parquet 与所有混合密度上无任何负例。
- **验证与 ISA**：
  - `zig build test -Doptimize=ReleaseSafe`、`zig build test-core test-memory -Doptimize=ReleaseFast`、`zig build test-core test-memory -Doptimize=ReleaseSafe -Dcpu=baseline` 全通过；
  - 真机与 **QEMU 8.2.2**（`-cpu Haswell`）通过完整 21/21 `tests/guard_pages.zig`（含只读剩余后缀守卫）与 6/6 `experimental qword mask` 测试；
  - 仓库 `isa_audit` 确认工作区 `probe-v3.o`（4 函数 60 指令）仅需 `['avx', 'avx2', 'popcnt']`（无 AVX-512，剔除 AVX2 严格拒绝），`probe-base.o`（4 函数 335 指令）仅需 `['sse', 'sse2']`。

[严格同契约压缩汇总、64 位原始 CSV 与仓库 ISA 报告](archives.md) (`compress_wide_qword_contract_screen.tar.gz`)。
