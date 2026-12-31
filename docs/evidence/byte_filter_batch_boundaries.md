# AVX2 字节 `filterInto`：无符号比较偏移、内聚拆分与批边界/短输入优化

基线 `9a352bd`（代码对照 `21c6c99` 同契约）。针对 `byte_filter_batch_tail.md` 留下的 `128/129B` 全保留（曾 `0.905–0.983×` Clang Highway）、`129B` 空批单命中（`drop_batch_tail_hit`）及 `33/65B` 短输入缺口，本轮在保持严格精确前缀与可恢复契约的前提下完成以下四项改进，并将 x86 字节筛选实现拆分为独立内聚模块 `src/ops/filter_bytes_x86.zig`（`src/algorithms.zig` 从 319 行精简至 103 行）：

## 核心改动与根因

1. **无符号向量 `<`/`>` 符号偏移（`src/block.zig::useUnsignedBiasX86`）**：在非 AVX-512 的 x86_64 LLVM 后端对 `>=128`-bit 的 `u8/u16/u32` 向量将 `a < b`/`a > b` 降为 `(a +% msb) < (b +% msb)` 有符号比较，使 `(x -% 9) > 4` 折叠为单条 `vpaddb + vpcmpgtb`，将每 32B 空白谓词从 5 指令降至与 Clang Highway 相同的 4 指令（`vpcmpeqb + vpaddb + vpcmpgtb + vpandn`）。
2. **消除 ReleaseFast 死断言与结构体栈临时量**：`filterInto` 的 `memory.disjoint` 断言按 `if (@inComptime() or std.debug.runtime_safety)` 保护（保留 Debug/ReleaseSafe/comptime 检查，消除 ReleaseFast 入口 5 条无用测试指令），x86 内部路径返回 `packed struct PackedFilterResult`。
3. **批边界、32/64B 无循环快路径与外置混合循环（`src/ops/filter_bytes_x86.zig` + `src/ops/compact_x86.zig`）**：
   - 128B 批处理改用平衡树 `masks[0]&masks[1] & masks[2]&masks[3]` 与 `maskBits`；批末剩 `0/1B` 原地直出（`appendOneByte`），`2..7B` 直跳共享短尾，`8..31B` 内联收尾，`>=32B` 混合尾部外置为 `noinline finishLongTail` 消除每迭代栈溢出。
   - `32..63B` 走无循环单 32B 块、`64..127B`（`dst.len >= 64`）走双 32B 全保留并行判定；`2..3B` 混合输入用 `@ctz` 标量索引免除查表与 `PSHUFB`；新增 `storeMixedBitsOutOfLine` 与 `storeSelectedNonEmptyShort`。

## 四组同 ELF 92 用例独立重算结果（真实 Highway `cf2ce3b1` + Vort `e3146d05`）

使用 `tools/benchmark_byte_filter.py --aa --short-capacities --batch-boundaries`（92 用例 × 5 进程 × 25 轮，`portable / portable_b` A/A 校准中位数四组均为 `1.0000×`），在 i9-13900K 空闲 P 核（CPU 6, 12）分别对照 Clang 21 与 GCC 13 构建的 Highway。拆分 `src/ops/filter_bytes_x86.zig` 后编译对象与实测对象 `.text`（15,631 B）与 `.rodata`（2,048 B）**逐字节一致**，且原始 `samples.ndjson.gz`（90,160 行）与 `summary.json` 逐行核验一致。

- **全 92 用例总几何平均（`HW*` 为同轮最快实测 Highway 变体）**：
  - **CPU 6 Clang 21**：`HEAD/cand = 1.100×`（72/92 `>=0.995×`），**`HW*/cand = 1.189×`**（HEAD `1.081×`；`>=1.0×` 67/92，`>=0.995×` 75/92）。
  - **CPU 12 Clang 21**：`HEAD/cand = 1.100×`（70/92 `>=0.995×`），**`HW*/cand = 1.188×`**（HEAD `1.081×`；`>=1.0×` 70/92，`>=0.995×` 78/92）。
  - **CPU 6 GCC 13**：`HEAD/cand = 1.197×`（90/92 `>=0.995×`），**`HW*/cand = 1.547×`**（HEAD `1.292×`；**`92/92 >= 1.0×`**）。
  - **CPU 12 GCC 13**：`HEAD/cand = 1.196×`（90/92 `>=0.995×`），**`HW*/cand = 1.545×`**（HEAD `1.292×`；**`92/92 >= 1.0×`**）。

| 目标/关键用例 | C6 Clang `HW*/cand` | C12 Clang `HW*/cand` | C6 GCC `HW*/cand` | C12 GCC `HW*/cand` |
|---|---:|---:|---:|---:|
| `all_128` | **1.140×**（2.92 ns） | **1.140×**（2.92 ns） | **1.399×**（2.74 ns） | **1.381×**（2.77 ns） |
| `all_129` | **1.282×**（3.10 ns） | **1.293×**（3.10 ns） | **1.294×**（3.10 ns） | **1.294×**（3.10 ns） |
| `drop_batch_tail_hit` | **1.238×**（3.68 ns） | **1.231×**（3.28 ns） | **1.222×**（3.28 ns） | **1.263×**（3.28 ns） |
| `prefix_33` | **1.502×**（1.94 ns） | **1.464×**（1.99 ns） | **1.455×**（2.00 ns） | **1.455×**（2.25 ns） |
| `prefix_65` | **1.500×**（2.55 ns） | **1.434×**（2.55 ns） | **1.691×**（2.24 ns） | **1.808×**（2.49 ns） |
| `lzfse_v1` / `lzfse_v2` | **1.121× / 2.312×** | **1.119× / 2.307×** | **3.090× / 2.669×** | **3.093× / 2.921×** |
| `half_kept` | **1.608×** | **1.604×** | **5.200×** | **5.241×** |

### 公开保留的负条件、验证与严格 ISA 审计

- **Clang ELF 布局偏移与残余负例**：
  - 同一段机器码在 GCC 链接 ELF（`short_limited_4..7` `2.00–2.01 ns`，`1.18×` HEAD / `1.18×` GCC Highway）与 Clang 链接 ELF（`vpinsrd` 跨 64B DSB 窗口，升至 `2.92 ns`，`0.875×` HEAD / `0.766–0.817×` Clang Highway）存在明确的代码布局敏感性；
  - 既有 Clang Highway 领先项均相对旧版收敛但尚未全部翻正：`none_kept`（`0.941–0.945×`，旧版 `0.851×`）、`limited_v1`（`0.824–0.833×`，旧版 `0.797–0.804×`）、`all_255_capacity_191`（`0.915–0.917×`）、`short_two_apart_2`/`short_two_late_2`（`0.884–0.897×`）与 `short_mixed_4..6`（`0.945×`）；GCC 链接下 `all_127` 相对旧版 `0.95×`（仍 `1.77–1.81×` GCC Highway）。
- **验证与 ISA**：
  - `zig build test -Doptimize=ReleaseSafe`、`zig build test-core test-memory -Doptimize=ReleaseFast`、`zig build test-core test-memory -Doptimize=ReleaseSafe -Dcpu=baseline`（含新增无符号 wraparound 比较与全批边界单测）、`test-aarch64-compile test-riscv64-compile check-cross` 全通过；
  - 穷举 52 种关键长度 `0..264` 双页边 `PROT_NONE` 保护页压力测试（`u8`/`i8` 全容量与全模式）在 `ReleaseSafe` 与 `ReleaseFast` 全通过；
  - 仓库 `isa_audit` 确认 `wt-v3.o`（9 函数 3,969 指令）仅需 `['avx', 'avx2', 'bmi', 'bmi2', 'cmov', 'nopl', 'popcnt']`（无 AVX-512，剔除 AVX2 严格拒绝），`wt-base.o`（2 函数 838 指令）仅需 `['nopl', 'sse2']`。

[92 用例四组原始样本与仓库 isa_audit 归档](archives.md) (`byte_filter_batch_boundaries_screen.tar.gz`)。
