# x86-64 AVX2/SSSE3/SSE2 2/3/4/8 通道交错读写转置重构证据（`src/interleaved/x86_avx2.zig` & `x86_sse.zig`）

本轮根治了 LLVM 21 在编译 Zev 递归 `@shuffle` `unzip`/`zip` 时爆发的严重交错读写栈标量化退化（原 `loadInterleaved(4, u8)` 退化为 **530 条指令 + 123 次栈写 + 498 条标量字节指令**，`load/storeInterleaved(8, u8)` 高达 **1,054–1,056 条指令 + 255 次栈写**），在全 4 档 x86-64 配置下实现全通道（`2, 3, 4, 8`）与全元素宽度（`8/16/32/64` 位，覆盖全部 10 种类型 `u8/i8/u16/i16/u32/i32/f32/u64/i64/f64`）纯寄存器向量转置。

## 1. 关键代码变更与结构
- **`src/interleaved/x86_avx2.zig`（新建，602 行）**：256 位 AVX2 `c2`/`c3`/`c4`/`c8` 交错加载与存储核；加载采用 128 位配对 `vmovdqu` + `vinserti128`（`loadPair128`/`loadPair128Last`）避免 P/E 核跨 lane `vperm2i128` 瓶颈及 QEMU 8.2.2 TCG 内存形式 `vinserti128` 的尾部保护页 32B 越界读；存储采用连续 32B `vinserti128` + `vperm2i128` 写出消除 P 核分裂写惩罚。
- **`src/interleaved/x86_sse.zig`（新建，530 行）**：128 位 SSE2/SSSE3/SSE4.1 `c2`/`c3`/`c4`/`c8` 转置核，并支持 64B 宽逻辑向量在 x86 上对半拆解直达原生转置核。
- **`src/interleaved/x86.zig`（414 行）**：完整保留既有已调优的 RGB3 / narrow-sat / U24 路径，并收紧 `mixLanes`/`unpackWordSlices`（`vpblendd $0x88`）防止 LLVM 拆分加载。
- **`src/interleaved.zig`（372 行）**：`loadFull`/`storeFull` 按目标特性分派至 `x86_avx2.zig` / `x86_sse.zig` / `x86.zig`，保持 `comptime` 与非 x86 目标语义不变。
- **`src/interleaved_tests.zig`（454 行）与 `tests/interleaved_guard_pages.zig`（新建，104 行）**：全 10 类型 × 4 通道 × 16/32/64B 宽度矩阵、精确浮点位型保留（`-0.0`、qNaN、sNaN）、`comptime` 求值、非对齐偏移及前后 `PROT_NONE` 保护页。

## 2. 真实循环反汇编对比（96 个循环核，`-OReleaseFast`）
- `x86_64_v3`：总指令数 **11,711 → 3,530**（**-69.9%**），存在栈写核数 **38 → 0**（主工作区 96 导出核实测 `stack_mov = 0`）。
- `x86_64_v2`：总指令数 **11,385 → 4,630**（**-59.3%**），栈写核数 **47 → 11**。
- `baseline`：总指令数 **14,192 → 5,926**（**-58.2%**），栈写核数 **54 → 17**。

典型 `x86_64_v3` 循环核对比（`HEAD → Cand` 指令数 | 栈写 | 标量字节指令）：
- `load_32b_c2_u8`: `264 → 27` | `56 → 0` | `240 → 0`
- `load_32b_c4_u8`: `530 → 41` | `123 → 0` | `498 → 0`
- `load_32b_c4_u16`: `270 → 40` | `58 → 0` | `244 → 0`
- `load_32b_c4_u32`: `144 → 38` | `26 → 0` | `0 → 0`
- `load_32b_c8_u8`: `1054 → 80` | `255 → 0` | `1018 → 0`
- `store_32b_c8_u8`: `1056 → 71` | `255 → 0` | `1020 → 0`

## 3. 四核双序同 ELF 原始 CSV 独立重算（194,400 行，i9-13900K）
实验配置：P 核 `6, 12` 与 E 核 `18, 20`，3 进程 × 25 轮/核（`fwd`/`rev`），长度 `256, 1024, 4096` 帧，对比 HEAD `328098c` 与 Pinned Highway `cf2ce3b1`（Clang-21 + GCC-13，静态 `HWY_AVX2`）。以下数值全部由主工作区脚本从 `bench_raw.csv`（194,400 行）独立逐行复算：

- **A/A 校准（`cand / cand_aa`，576 单元）**：`GM = 1.0010`，`median = 1.0000`，`p05 = 0.9838`，`p95 = 1.0159`。
- **对 HEAD（576 单元，含 `c2/c3/c4/c8`）**：
  - 总几何均值：**2.141×**（P 核 **2.387×**，E 核 **1.920×**；Load **2.383×**，Store **1.923×**）；
  - 按通道：`c2` **1.963×**（最高 `11.22×`）、`c3` **1.436×**（最高 `3.08×`）、`c4` **1.976×**（最高 `10.08×`）、`c8` **3.771×**（最高 `17.26×`）。
- **对 Pinned Highway（432 单元，`c2/c3/c4` × `u8/u16/u32/f32/u64/f64`）**：
  - `HW_clang / cand`：**1.198×**；`HW_gcc / cand`：**1.151×**；
  - **`bestHW / cand` (`min(HW_clang, HW_gcc)`)**：总几何均值 **1.115×**（P 核 **1.135×**，E 核 **1.096×**；Load **1.151×**，Store **1.081×**）；
  - 按通道：`c2` **1.132×**（最高 `1.93×`）、`c3` **1.087×**（最高 `1.82×`）、`c4` **1.128×**（最高 `2.16×`）。
- **明确保留的尾部负例**：对 HEAD 有 `21/576` 单元 `< 0.97×`（最低 E 核 `store_c4_u8` 1024 为 `0.838×`，四核中位仍 `1.09×`）；对 `bestHW` 有 `52/432` 单元 `< 0.97×`（最低 P 核 `store_c2_u8` 256 为 `0.801×`，`len=4096` 升至 `1.01×`）。完整逐单元汇总与原始 CSV 归档于 `interleaved_x86_transpose.tar.gz`。

## 4. 正确性、QEMU Haswell 保护页与四档位严格 ISA 审计（主工作区实测）
- **主工作区测试与跨目标构建**：`zig build test-core test-memory`（`ReleaseSafe` / `ReleaseFast` / `ReleaseFast -Dcpu=baseline` / `ReleaseFast -Dcpu=x86_64_v2`）与 `zig build test-aarch64-compile test-riscv64-compile check-cross` 全通过。
- **QEMU 8.2.2 Haswell `PROT_NONE` 保护页（`tests/guard_pages.zig`, `-OReleaseFast -target x86_64-linux-musl`）**：
  - `x86_64_v3`：**38/38 PASS**；
  - `baseline+avx2+popcnt`：**38/38 PASS**；
  - `baseline`：**36/36 PASS**（2 项 AVX2 专属用例 SKIP）。
- **四档位严格 ISA 审计（`isa_audit.x86.verify`, `allow_xgetbv=False`, 96 导出循环核）**：
  - `baseline`：89 funcs / 5,739 insns，实测仅 `['nopl', 'sse', 'sse2']` — PASS；
  - `x86_64_v2`：89 funcs / 4,453 insns，实测仅 `['nopl', 'sse', 'sse2', 'sse4_1', 'ssse3']` — PASS；
  - `baseline+avx2+popcnt`：78 funcs / 2,961 insns，实测仅 `['avx', 'avx2', 'nopl']`（`stack_mov = 0`）— PASS；
  - `x86_64_v3`：78 funcs / 2,929 insns，实测仅 `['avx', 'avx2', 'nopl']`（`stack_mov = 0`）— PASS；
  - 负例验证：`x86_64_v3` 目标被 `baseline` 与 `x86_64_v2` 严格拒绝 — PASS。

原始 194,400 行 CSV、汇总表、反汇编对比与 ISA 审计 JSON 归档于同目录 `docs/evidence/interleaved_x86_transpose.tar.gz`。
