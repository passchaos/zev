# x86-64 精确尾部访存（`Block.Tail`）与 `Mask.first` 优化证据（`src/ops/tail_x86.zig` & `src/mask.zig`）

本轮彻底清除了 Zev 核心 `Block.Tail`（`loadOr`/`store`/`active`）与 `Mask.first`（及 AVX2 `16×16b` `Mask.count`、`QwordAvx2.first`）在 x86-64 上的两项基础代码生成退化：原 `Block.Tail.loadOr`/`store` 会强制 32B 动态栈对齐（`andq $-32, %rsp`）、溢出至栈、`vzeroupper` 并外调 `memcpy`；原 `Mask.first` 在 `vpmovmskb` 之后退化为 21–32 条指令的 `vpminub` 水平归约树与栈写。

## 1. 关键代码变更与结构
- **`src/ops/tail_x86.zig`（新建，411 行）与 `src/block.zig`（+29 行）**：
  - **精确 2 的幂重叠读写（`loadOr`/`store`）**：覆盖全部 10 种元素类型（`u8/i8/u16/i16/u32/i32/f32/u64/i64/f64`）、128b/256b 宽度与 `baseline` SSE2 至 `x86_64_v3` 全档位。读写 `[0..w]` 与 `[byte_len-w..byte_len]`（`w ∈ {16, 8, 4, 2, 1}`）绝不触碰 `[ptr, ptr + byte_len)` 之外的任何字节——零 `memcpy` 调用、零栈对齐、零 `vzeroupper`，同时天然避免原生与 QEMU 8.2.2 Haswell `VPMASKMOV` 页边风险；`loadOr` 配合 `vpshufb`/表掩码 `XOR fill` 严格保留任意多字节填充位型（含 `-0.0` 与 NaN 载荷）。
  - **`Tail.active`**：使用 64B 对齐 `prefix_masks` 表指针减法直接加载，消除原 43–209 条指令的向量对比/局部寄存器依赖停顿（`x86_64_v3` 缩至 **10–11 条指令**）。
- **`src/mask.zig`（+57/-6 行）**：
  - 以位掩码提取取代 `std.simd.firstTrue` 的水平 `vpminub` 树（`u8x32` `32→12` 指令，`u16x16` `30→13` 指令，`u32x8` `26→12` 指令，零栈写）；AVX2 `16×16b` 直接对 32 位 `vpmovmskb` 右移 1 位消除跨 lane `vextracti128 + vpacksswb`。
  - **严格 BMI1 ISA 隔离**：无 BMI 档位（`baseline`、`x86_64_v2`、`baseline+avx2+popcnt`）显式发出原生 `bsfl`/`bsfq`（`tzcnt = 0`），仅 BMI 档位（`x86_64_v3`）使用 `@ctz`（`tzcnt`）。
- **测试覆盖**：新增 `src/ops/tail_tests.zig`（215 行）、扩充 `src/mask_tests.zig`（+134 行）与 `tests/tail_guard_pages.zig`（207 行，覆盖全部 10 类型、128b/256b、全部尾长 `1..N-1`、页边偏移 `4096-64..4096` 与 `PROT_READ` 只读后缀）。

## 2. 四核双序同 ELF 原始 CSV 独立重算（13,440 行 / 224 单元，i9-13900K）
实验配置：P 核 `6, 12` 与 E 核 `18, 20`，同 ELF 链接 HEAD `c2e3d4d`、A/A 对照（`head_aa`）、Candidate 及 Pinned Highway `cf2ce3b1`（Clang-21 + GCC-13，取单点最快 `bestHW`），3 进程 × 20 轮正反双序/核。以下数据全部由主工作区脚本从 12 份原始 CSV 独立逐行复算：

- **全局 A/A 校准（224 单元）**：`GM = 1.0002`，`median = 1.0000`，全范围 **`[0.9926, 1.0089]`**。
- **全 224 单元总几何均值**：**3.488× HEAD** / **1.283× bestHW**。

| 基准组 | 单元数 | P: HEAD/c | P: bestHW/c | E: HEAD/c | E: bestHW/c | 4 核 HEAD/c | 4 核 bestHW/c |
|---|---:|---:|---:|---:|---:|---:|---:|
| `tail_loador` (`u8/u16/u32/f32/u64/f64`, 128b/256b) | 64 | **7.54×** | **1.43×** | **4.98×** | **1.61×** | **6.13×** | **1.52×** |
| `tail_store` (`u8/u16/u32/f32/u64/f64`, 128b/256b) | 64 | **5.45×** | **1.21×** | **3.82×** | **1.79×** | **4.56×** | **1.47×** |
| `tail_active_sel` (`u8x32/u16x16/u32x8/u64x4`) | 16 | **2.62×** | **1.06×** | **2.61×** | **1.26×** | **2.62×** | **1.15×** |
| `chunks_stream` (完整流式 `len=1..255` 非整倍尾) | 32 | **2.04×** | **1.12×** | **1.48×** | **1.16×** | **1.74×** | **1.14×** |
| `mask_first` (`u8/u16/u32/u64`, 128b/256b) | 48 | **2.11×** | **1.01×** | **1.93×** | 0.91× | **2.01×** | 0.96× |

注：明确保留局部负例——`mask_first` 在 E 核（尤其是 `u16x16`/`u32x4` 随机短序列）对单点最快 Highway `FindFirstTrue` 为 `0.91×`（相对旧 Zev 仍大幅提速 `1.93×`，P 核 `2.11×` HEAD / `1.01×` `bestHW`），`tail_store` 在随机长 `u32x8`/`f32x8`/`u32x4` P 核较无页边守卫的 Highway `MaskedStore` 存在 `0.71–0.85×` 微差（同时 E 核领先 `1.48–1.57×`，定长 `fix` 与完整 `chunks_stream` 全线胜出）。完整明细与 12 份原始 CSV 均归档于 `tail_mask_x86.tar.gz`。

## 3. 正确性、QEMU Haswell 三档 42/42 保护页与四档位严格 ISA 审计（主工作区实测）
- **主工作区构建与单测**：`zig build test-core`（`ReleaseSafe` / `ReleaseFast` / `ReleaseFast -Dcpu=baseline` / `ReleaseFast -Dcpu=x86_64_v2`）、`test-memory`（`ReleaseFast`）与 `test-aarch64-compile test-riscv64-compile check-cross` 全通过。
- **QEMU 8.2.2 Haswell `PROT_NONE` + `PROT_READ` 保护页（`tests/guard_pages.zig`, `-OReleaseFast -target x86_64-linux-musl`）**：
  - `x86_64_v3`：**42/42 PASS**；
  - `baseline+avx2+popcnt`：**42/42 PASS**；
  - `baseline`：**40/40 PASS**（2 项 AVX2 专属用例 SKIP）。
- **四档位严格 ISA 审计（`isa_audit.x86.verify`, `allow_xgetbv=False`, 零 `call`）**：
  - `baseline`：18 funcs / 738 insns，`calls=0, tzcnt=0, bsf=7`，仅 `['cmov', 'sse', 'sse2']` — PASS；
  - `x86_64_v2`：18 funcs / 568 insns，`calls=0, tzcnt=0, bsf=7`，仅 `['cmov', 'popcnt', 'sse', 'sse2', 'sse3', 'sse4_1', 'ssse3']` — PASS；
  - `baseline+avx2+popcnt`：18 funcs / 437 insns，`calls=0, tzcnt=0, bsf=7`，仅 `['avx', 'avx2', 'cmov', 'popcnt']`（零 BMI/tzcnt 泄露）— PASS；
  - `x86_64_v3`：18 funcs / 412 insns，`calls=0, tzcnt=7, bsf=0`，仅 `['avx', 'avx2', 'bmi', 'bmi2', 'cmov', 'popcnt']` — PASS；
  - 负例验证：`x86_64_v3` 目标被 `baseline`、`x86_64_v2`、`baseline+avx2+popcnt` 三档全部严格拒绝 — PASS。

原始 12 份四核 CSV、汇总表、反汇编对比与 ISA 审计 JSON 归档于同目录 `docs/evidence/tail_mask_x86.tar.gz`。
