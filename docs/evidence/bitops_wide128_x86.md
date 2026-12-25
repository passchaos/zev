# 128 位 32/64 位压缩展开、成对宽化加与统一动态移位/循环移位 x86 证据

- **基线提交**：`8eba8b7`（开发基线 `e4f76de`，三方干净合入）
- **新增 / 修改文件**：
  - `src/ops/bits_x86.zig`（352 行，新增内聚模块：`pairwiseWideningAdd`、`shiftLeft`/`shiftRight`/`rotateLeft`/`rotateRight`、`mulHighBytes`）
  - `src/ops/compact_wide_x86.zig`、`src/ops/expand_x86.zig`、`src/ops/expand_qword_x86.zig`、`src/intrinsics/x86_avx2.zig`、`src/mask.zig`、`src/block.zig`、`src/ops.zig`、`src/ops/integer.zig`
  - `src/ops/bits_tests.zig`（288 行，新增测试）、`src/root.zig`（+1 行）
  - `tests/compact/wide128_guard.zig`（236 行，新增保护页/只读后缀测试）、`tests/guard_pages.zig`（+1 行）
- **归档原始包**：`docs/evidence/bitops_wide128_x86_screen.tar.gz`（38,400 行 4 核原始 CSV、反汇编指令对照与严格 ISA 审计 JSON）。

## 1. 实现要点与负结果取舍

1. **128 位 `u32/i32/f32`（4-lane）与 `u64/i64/f64`（2-lane）压缩/展开**：
   - 紧凑 256B（`dword4_shuf`）与 64B（`qword2_compress_controls`）无分支 `vpshufb` 压缩；`compressStore` 经 P/E 双核实测择优：`4×32` 采用 `vpshufb + vpmaskmovd`、`2×64` 采用 `vpshufb + 8B/8B` 精确重叠写（严格零越界）。
   - `expand`/`expandLoad` 采用 XOR-fill `vpshufb`（100% 保留 `-0.0`/qNaN/sNaN 载荷）与 4 KiB 页边冷守卫 `vpmaskmovd`/`vpmaskmovq`；`Mask.Of(D)` 子字节 SROA 扩展至 `D.N == 2` 与 `D.N == 4`。
   - 指令数：`compress_u32x4` **64→7**、`compressStore_u32x4` **59→14**、`expand_u32x4` **56→11**、`expandLoad_u32x4` **61→27**、`compress_u64x2` **42→7**。
2. **`pairwiseWideningAdd`（SSE2 / SSSE3 / AVX2）**：
   - `i16->i32` 单指令 `vpmaddwd(a, 1)`（**15→5**），`u8->u16` 与 `i8->i16` 单指令 `vpmaddubsw`（**12/16→5/6**），`u16->u32` 与 `u32->u64` 位掩码+移位+加，`i32->i64` 偏置无符号拆分加。
3. **动态移位/循环移位（`shiftLeft`/`shiftRight`/`rotateLeft`/`rotateRight`）**：
   - 以标量计数向量移位（`psll/psrl/psra.{w,d,q}`）替代逐 lane 变长移位（`rotl_u16` **32→12**、`shl/shr_u16` **18→7**、`rotl_u8` **21→15**）；32/64 位循环移位传参 `0 -% count` 让 LLVM 在循环内稳定降为 1-uop `vpsllvd/q`，消除 P 核回归。
4. **`mulHigh` 取舍**：
   - `u8`/`i8` 启用 `mulHighBytes`（P 核 **1.05×** HEAD，四核领先 Highway **1.11–1.62×**）。
   - **`u64`/`i64` 负结果保留未改**：A/B 实测 AVX2 4 乘积 `vpmuludq` 在 E 核反而慢于当前 GPR `mulxq`/`imulq`（CPU 20：`u64` 645k vs 469k cyc，`i64` 895k vs 380k cyc；现行 GPR 方案在 E 核已领先 Highway `vpmuludq` **1.58–2.32×**），保留原实现不盲改。

## 2. 四核同 ELF 独立复算（`x86_64_v3`, ReleaseFast）

- **配置**：同 ELF 联结 `head`（`e4f76de`）、`cand`、`aa`、Highway `cf2ce3b1`（Clang-21 + GCC-13），`fwd`+`rev` 交替，P 核 `6, 12` 与 E 核 `18, 20`，3 进程 × 20 轮/核，32 项全部逐位校验通过，共 **38,400** 行。
- **校准**：P 核 `AA GM=1.0039`，E 核 `AA GM=1.0129`。全 32 项四核总几何均值：**HEAD `2.383×` / 最快 Highway `1.227×`**（P 核 `2.277× / 1.181×`，E 核 `2.494× / 1.275×`）。

| 分组 | P 核 HEAD/c | P 核 bestHW/c | E 核 HEAD/c | E 核 bestHW/c |
|---|---:|---:|---:|---:|
| 128 位 32/64 压缩/展开（10 项） | **3.67×** | **1.21×** | **4.04×** | **1.37×** |
| `pairwiseWideningAdd`（6 项） | **2.39×** | **1.55×** | **1.50×** | **1.31×** |
| 动态 `shift`/`rotate`（12 项） | **1.95×** | **1.09×** | **2.91×** | **1.08×** |
| `mulHigh` `u8`/`i8`（2 项） | **1.05×** | **1.29×** | 1.01× | **1.49×** |
| `mulHigh` `u64`/`i64`（保留 GPR 负例） | 1.00× | 0.72× | 1.01× | **1.91×** |

保留微差负例：`compress_u32x4_pred`（`0.90–0.93×` HW\*，HEAD 提速 `9.5–12.6×`）、P 核 `pw_u16_u32`（`0.96–0.97×` HW\*）与 P 核保留 GPR 的 `mulHigh_u64/i64`（`0.59×`/`0.86×` HW\*，E 核达 `1.58–2.32×`）。

## 3. 正确性、保护页与四档位严格 ISA 审计

- **工作区全量验证**：`zig build test -Doptimize=ReleaseSafe`、`test-core test-memory`（`ReleaseFast`/`baseline`/`x86_64_v2`）与 `test-aarch64-compile test-riscv64-compile check-cross` 全通过。
- **QEMU 8.2.2 Haswell 保护页**：`x86_64_v3` **36/36 PASS**、`baseline+avx2+popcnt` **36/36 PASS**、`baseline` **34 passed / 2 pre-existing AVX2-only skips / 0 failed**（含全部 6 类型只读后缀与双页边 `PROT_NONE` 测试）。
- **工作区严格 ISA 审计（`isa_audit.x86.verify`，`allow_xgetbv=False`）**：
  - `baseline`：26 导出函数 / 632 指令 **PASS**（零 `ssse3`/`avx`）
  - `x86_64_v2`：26 导出函数 / 603 指令 **PASS**（零 `avx`）
  - `baseline+avx2+popcnt`：26 导出函数 / 306 指令 **PASS**（零 `bmi`/`bmi2`）
  - `x86_64_v3`：26 导出函数 / 306 指令 **PASS**
  - 3 组跨档位负例全部正确拒绝。
