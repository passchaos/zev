# x86-64 AVX2 字节寄存器 `Block.compress`（8/16/32-lane）与 4 路展开 `findFirst`

基线 `2625419`。本轮在不改动 `compressStore`/`filterInto` 且严格遵守高位清零、`!@inComptime()` 与双页边 `PROT_NONE` 访存契约的前提下，消除两处高频标量/栈瓶颈：

## 1. 无分支零栈字节寄存器 `Block.compress`（`u8`/`i8`，8/16/32-lane）

此前 `src/ops.zig::compress` 对字节类型回退至栈缓冲 + `compressStore`（32-lane 高达 160 条指令、含 store-forwarding 停顿与分支）。本轮在 `src/ops/compact_x86.zig` 新增无分支寄存器路径（仅增 2,240 B 64B 对齐 `.rodata`）：
- **8-lane**：单次 `VPSHUFB`（`compact_bytes.permutations[bits]`，`0xff` 硬件清零尾段），**80→7 指令**；
- **16-lane**：双表（`permutations[lo]` + `permutations_hi[hi]`）+ 144 B `merge_16[popcnt(lo)]` 两步 `VPSHUFB`，**86→13 指令**；
- **32-lane**：双 16B 压缩 + `VINSERTI128` 广播高半 + 48 B 滑窗 `shift_h1_window[16 - popcnt(lo16)]` 单次 `VPSHUFB` + `VPOR`，**160→33 指令**。

### 四核同 ELF 独立重算（4,500 行配对样本，14 寄存器用例，A/A GM `1.0030`）
（固定对照 pinned Highway `cf2ce3b1` Clang-21 / GCC-13；注意 Zev 严格保证未选高 lane 归零，契约强于 Highway `Compress`）：
- **全 14 项总几何均值**：相对 HEAD **4.89×**（P 核 **5.78×** / E 核 **4.14×**），相对最快 Highway **2.37×**（P 核 **2.72×** / E 核 **2.08×**）；
- 典型项：
  - `u8x8_bits_tp_50`：P 核 **24.46×** HEAD / **2.26×** HW*；E 核 **14.92×** HEAD / **2.09×** HW*；
  - `u8x16_pred_tp_50` / `bits_tp_50`：P 核 **7.33–8.56×** HEAD / **6.39–7.44×** HW*；E 核 **4.80–5.71×** HEAD / **3.72–4.74×** HW*；
  - `u8x32_pred_tp_50`（12%/50%/87% 密度）：P 核 **3.99–4.22×** HEAD / **3.22–3.24×** HW*；E 核 **2.15–4.68×** HEAD / **1.98–2.02×** HW*；
  - `u8x32_cstore_50` 回归守卫：P/E 核 `1.00–1.02×` HEAD（无退化）。

## 2. 4 路展开 `z.findFirst`（`src/ops/find_x86.zig`，全 10 种元素类型）

支持 AVX2（32B）与 SSE2（16B）全 10 类型（`u8/i8/u16/i16/u32/i32/u64/i64/f32/f64`）：首向量即检（早命中仅一次长度分支）、严格界内重叠短加载（16/8/4B `loadPair16`，绝不向 `predicate` 暴露越界或合成零元素）、64B 对齐 4 向量展开 + 树形 OR 合并单分支 + 冷 `resolve4`、界内有界收尾，且无 BMI 目标显式发 `bsfl`（零 `tzcnt` 泄露）。

### 四核同 ELF 独立重算（51,900 行配对样本，167 非空用例，A/A GM `1.0063`）
- **总几何均值（len > 0）**：相对 HEAD **1.57×**（P **1.54×** / E **1.61×**），相对最快 Highway `FindIf` **1.15×**（P **1.11×** / E **1.20×**），`u8_eq` 相对 `memchr` **1.42×**；
- 分类型四核几何均值（vs HEAD / vs 最快 Highway）：
  - `u8_eq`（40 例）：**1.78×** / **1.21×**（`memchr` **1.42×**）；`u8_gt`（11 例）：**2.11×** / **1.17×**；
  - `u16_eq`（26 例）：**1.61×** / **1.27×**；`u32_eq`（26 例）：**1.56×** / **1.09×**；
  - `u64_eq`（26 例）：**1.32×** / **1.08×**；`f32_gt`（26 例）：**1.41×** / **1.11×**；`f64_gt`（12 例）：**1.42×** / **1.11×**。

## 3. 验证、QEMU 保护页与四档位严格 ISA 审计

- 工作区全量通过 `zig build test`（ReleaseSafe）、`test-core test-memory`（ReleaseFast、`-Dcpu=baseline`、`-Dcpu=x86_64_v2`）与 `test-aarch64-compile test-riscv64-compile check-cross`；
- 真机与 `qemu-x86_64-static -cpu Haswell` 通过全部 **25/25** 保护页测试（含新增 `tests/find_guard_pages.zig` 覆盖全 10 类型前后双 `PROT_NONE` 页边、空切片指向 `PROT_NONE` 与零值 panic 谓词）；
- 父侧严格 `isa_audit.x86.verify` 独立审计工作区 15 函数：
  - `baseline`（2,219 insns）：`['sse', 'sse2']`；
  - `x86_64_v2`（2,132 insns）：`['sse', 'sse2', 'sse4_1']`；
  - `baseline+avx2+popcnt`（1,568 insns）：`['avx', 'avx2', 'popcnt']`（零 BMI 泄露）；
  - `x86_64_v3`（1,386 insns）：`['avx', 'avx2', 'bmi', 'popcnt']`，负对照按预期拒绝。

[四核原始 CSV、反汇编与 ISA 审计归档](archives.md) (`byte_compress_find_x86_screen.tar.gz`)。
