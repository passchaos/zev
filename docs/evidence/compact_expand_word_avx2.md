# x86-64 AVX2 16 位 `u16`/`i16` 块压缩与展开（8-lane / 16-lane）

基线 `69e9725`。此前 `Block(u16/i16, .{ .fixed = 8 | 16 })` 的 `compress`、`compressStore`、`expand`、`expandLoad` 全部回退到标量逐 lane 循环（95–244 指令）。本轮拆分两个内聚模块 `src/ops/compact_word_x86.zig` 与 `src/ops/expand_word_x86.zig`，配合 `src/intrinsics/x86_avx2.zig`（`maskloadDwords128`）与 `src/mask.zig`（`native_bits` 原生 `@popCount` 与 `toBits()` 共享 CSE），完整实现严格精确前缀契约的 AVX2 + POPCNT 快路径：

## 核心实现与精确访存契约

1. **寄存器 `compress`**（`src/ops/compact_word_x86.zig`）：
   - 8-lane：单次 64B 对齐 `compress8_controls[bits]` 驱动 16B `VPSHUFB`（`0x80` 自动零填尾段），**95→7 指令**；
   - 16-lane：高低 8-lane 并行 `VPSHUFB` + `shift_hi_controls[popcnt(lo)]` 跨 lane 对齐合并，**215–218→16 指令**。
2. **精确前缀 `compressStore`**：
   - 8-lane 使用 `overlap_store8_controls` 将首尾对齐至 2/4/8B 精确重叠写（`count == 0` 直接返回不解引用指针）；
   - 16-lane 使用 `align_hi_controls`/`tail8_controls` 精确 2/4/8/16B 重叠写，严格停留在 `dst[0..count]` 内，绝不触碰只读尾段或 `PROT_NONE` 保护页。
3. **寄存器 `expand` 与精确前缀 `expandLoad`**（`src/ops/expand_word_x86.zig`）：
   - 8-lane `expand`：XOR-fill + 16B `VPSHUFB` + XOR-fill，**110→11 指令**；16-lane `expand`：`align_hi_controls[k]` 提取高半窗口 + 双 16B `VPSHUFB`，**241–244→20 指令**；
   - 8-lane `expandLoad`：`(bits +% 1) <= 1` 合并全空/全满快路径 + 32B 合表 `load8_table`（单缓存行存 `VPMASKMOVD` 掩码与 `VPSHUFB` 控制）+ `VPINSRW(lane 7)`，并对 `(@intFromPtr(src.ptr) & 4095) > 4096 - 16` 挂冷路径 `loadPageEdge8` 守卫 4 KiB 页边；
   - 16-lane `expandLoad`：全空/全满快路径 + `count >= 8` 首尾重叠 16B 加载与 `expand8_suffix_controls` + `count < 8` 精确重叠 `readShortWords8`。

## 四核正反双链接同 ELF 独立重算结果（442,368 行原始样本）

固定对照 pinned Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`（Clang 21.1.8 + GCC 13.3.0，严格 8B `uint64_t` `LoadMaskBits`，`expandLoad` 对标 `min(LoadN+Expand, MaskedLoad+Expand)`），4 核（P 核 6, 12；E 核 18, 20）× 正反链接（`fwd`/`rev`）× 3 进程 × 24 轮 × 6 密度（`empty`/`sparse`/`half`/`dense`/`full`/`random_mixed`）。父侧独立从 24 份原始 CSV 逐轮配对重算：

- **A/A 控制**（1,344 单元）：`[0.9800, 1.0250]`，几何均值 **`1.0000`**；
- **全胜率**：**56/56** `(核型, 操作, 宽度, 模式)` 组合（含全部 **112/112** `fwd`/`rev` 分顺序组合）均超越最快 Clang/GCC Highway（单密度最差单元为 `rev CPU 12 expandLoad N=8 i16_lt half = 0.911×`，其组几何均值仍达 `1.179×`）：

| 操作 | 宽度 | P 核 (6, 12) 相对最快 Highway 几何均值 | E 核 (18, 20) 相对最快 Highway 几何均值 |
|---|---:|---|---|
| `compress` | N=8 | `u16_bmp` **2.811×** · `i16_lt` **1.242×** · `u16_lt` **1.105×** | `u16_bmp` **2.839×** · `u16_lt` **1.423×** · `i16_lt` **1.269×** |
| `compress` | N=16 | `u16_bmp` **7.211×** · `i16_lt` **5.937×** · `u16_lt` **5.230×** | `u16_bmp` **4.663×** · `i16_lt` **2.809×** · `u16_lt` **2.262×** |
| `compressStore` | N=8 | `u16_bmp` **4.691×** · `i16_lt` **3.631×** · `u16_lt` **3.459×** | `u16_bmp` **5.860×** · `i16_lt` **4.860×** · `u16_lt` **4.732×** |
| `compressStore` | N=16 | `u16_bmp` **7.669×** · `i16_lt` **5.853×** · `u16_lt` **5.287×** | `u16_bmp` **3.926×** · `i16_lt` **3.175×** · `u16_lt` **2.821×** |
| `expand` | N=8 | `bmp_z` **2.813×** · `bmp_f` **2.501×** · `u16_lt` **1.273×** · `i16_lt` **1.212×** | `bmp_f` **4.434×** · `bmp_z` **2.838×** · `i16_lt` **2.158×** · `u16_lt` **2.000×** |
| `expand` | N=16 | `bmp_f` **3.537×** · `bmp_z` **3.105×** · `i16_lt` **2.505×** · `u16_lt` **2.308×** | `bmp_f` **3.885×** · `bmp_z` **2.785×** · `i16_lt` **1.833×** · `u16_lt` **1.622×** |
| `expandLoad` | N=8 | `bmp_f` **1.558×** · `bmp_z` **1.295×** · `i16_lt` **1.179×** · `u16_lt` **1.157×** | `bmp_f` **1.618×** · `i16_lt` **1.426×** · `u16_lt` **1.310×** · `bmp_z` **1.126×** |
| `expandLoad` | N=16 | `bmp_f` **3.256×** · `bmp_z` **2.929×** · `i16_lt` **2.582×** · `u16_lt` **2.426×** | `bmp_f` **2.849×** · `i16_lt` **2.461×** · `u16_lt` **2.255×** · `bmp_z` **1.920×** |

## 验证、QEMU 保护页与严格 ISA 审计

- **全量单测与跨目标**：工作区通过 `zig build test`（ReleaseSafe）、`test-core test-memory`（ReleaseFast 及 `-Dcpu=baseline` ReleaseSafe，含全 256 组 8-lane 与全 65,536 组 16-lane 穷举验证及 `comptime` 求值）及 `test-aarch64-compile test-riscv64-compile check-cross`；
- **保护页验证**：新增 `tests/compact/word_guard.zig` 覆盖宽裕只读尾段、`PROT_NONE` 首/尾页边、16B 页边守卫阈值与空掩码零解引用，在真机与 `qemu-x86_64-static -cpu Haswell` 下 **24/24 全部通过**；
- **严格 ISA 审计（`isa_audit.x86.verify`）**：工作区 10 组导出符号经独立审计：
  - `baseline`：10 函数 1,652 指令，observed `['cmov', 'sse', 'sse2']`（0 违规）；
  - `baseline+avx2+popcnt`：11 函数 432 指令，observed `['avx', 'avx2', 'cmov', 'popcnt']`（0 BMI2 泄露）；
  - `x86_64_v3`：11 函数 434 指令，observed `['avx', 'avx2', 'bmi2', 'cmov', 'popcnt']`，负对照（v3 按 baseline 审计）按预期拒绝。

[四核 442,368 行原始 CSV、反汇编与 ISA 审计归档](archives.md) (`compact_expand_word_avx2_screen.tar.gz`)。
