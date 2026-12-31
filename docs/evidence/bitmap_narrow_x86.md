# x86-64 AVX2 8/16 位（`u8`/`i8`/`u16`/`i16`）批量 `compressBitmapInto` 与 `expandBitmapInto`

基线 `1e4f688`。此前仅 32/64 位元素具备 AVX2 批量位图压缩/展开路径，8 位与 16 位元素在 `compressBitmapInto` 落入逐位标量循环（`copySelected`）、在 `expandBitmapInto` 落入逐 8 元素带页边守卫的 `expandLoad`。本轮新增两个内聚模块 `src/bitmap_compress_narrow.zig`（358 行）与 `src/bitmap_expand_narrow.zig`（456 行），复用既有 64B 对齐 `VPSHUFB` 查表，保持 32/64 位路径不变：

## 核心实现与精确访存契约

1. **前向批量压缩（`src/bitmap_compress_narrow.zig`）**：
   - 在严格满足 `output <= input` 与 `max_end <= dst.len` 的主循环内发界内非掩码 8 元素向量写，兼顾同起点原地与独立输出及精确前缀契约（绝不修改 `dst[0..count]` 之外字节）；
   - `packBytes32`（`u8`/`i8`）：2×16B 源载入 + 4×`VPSHUFB` 复用 `permutations` / `permutations_hi`，并用 `compact_bytes.counts` 平衡 Port 1 `popcnt` 与 Load 端口；`packWords32`（`u16`/`i16`）：4×16B 源载入 + 4×`compact_word.compress(T, 8, ...)`；
   - L1 内联快路径（`< 4096` 元素）+ 外置 `compressAlignedBulk`（全 0 段 64 位跳扫、全 1 段内联 32B AVX2 复制或 `@memcpy`/`@memmove`，以及 16 位 `>= 512 KiB` 严格界内预取）；非 BMI 目标显式发 `bsfl`/`bsfq`。
2. **逆向批量展开（`src/bitmap_expand_narrow.zig`）**：
   - `expandBytes32` / `expandWords32`：以 16B 尾窗加载 + `suffixControlBytes16` / `expand8_suffix_controls` + 寄存器对寄存器 `std.simd.join`（规避 QEMU 8.2 `VINSERTI128` 内存操作数越界读）直接发 32B 存储；
   - 新增向量化 `fillSlice`（替代 LLVM 对 `u16` `@memset` 的标量 `movw` 循环）与 32B 对齐 `copyRunBackward`（256–1024 B 无 PLT 无跨行拆分），以及 L2/L3 规模 32B 逆向对齐外置循环；
   - 配套 `src/bitmap_window.zig::countShort` 加速 1–9 字节短位图窗口置位数校验。

## 四核正反双链接同 ELF 独立重算（1,520,640 行原始样本）

固定对照 pinned Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`（Clang 21 + GCC 13 × 16B/32B 全部 4 组变体取最快 `HW*`）及标量参考，320 唯一单元（`{compress, expand} × {u8, u16} × {64, 512, 4096, 131075, 1048579} × {sparse, half, dense, runs} × {disjoint, inplace} × offset {0, 3}`）× 4 核（P 核 6, 12；E 核 18, 20）× `fwd`/`rev` × 3 进程 × 20 实测轮。父侧直接从 24 份原始 CSV 逐轮配对独立重算：

- **A/A 控制**：总几何均值 **`0.9955`**；相对 HEAD 退化单元 **`0 / 320`**。

| 操作 | 类型 | 四核 `HEAD/cand`（P / E） | 四核 **`HW*/cand`**（P / E） | 四核 `Scalar/cand` | A/A GM |
|---|---|---:|---:|---:|---:|
| **`compress`** | **`u8`** | **4.710×**（4.826× / 4.597×） | **1.392×**（1.406× / 1.378×） | **2.525×** | 0.9908 |
| **`compress`** | **`u16`** | **4.777×**（4.690× / 4.865×） | **1.928×**（1.911× / 1.947×） | **2.115×** | 0.9927 |
| **`expand`** | **`u8`** | **3.293×**（3.438× / 3.155×） | **1.525×**（1.483× / 1.569×） | **5.009×** | 0.9992 |
| **`expand`** | **`u16`** | **2.211×**（2.282× / 2.142×） | **1.893×**（1.839× / 1.949×） | **4.173×** | 0.9994 |

- **公开保留边界**：`expand len=64`（`u8` `0.710×`、`u16` `0.899×` HW*，仍为 HEAD `1.42×`/`1.34×`）及 `u8 runs`（`0.62–0.96×` HW*）仍有校验与短段开销差距；在全部中大混合负载（`512..1M` `sparse`/`half`/`dense`）领先最快 Highway **1.16–4.45×**。

## 验证、QEMU 保护页与四档位严格 ISA 审计

- 工作区全量通过 `zig build test`（ReleaseSafe）、`test-core test-memory`（ReleaseFast、`-Dcpu=baseline`、`-Dcpu=x86_64_v2`）及 `test-aarch64-compile test-riscv64-compile check-cross`；
- 真机与 `qemu-x86_64-static -cpu Haswell` 通过全部 **29/29** 保护页测试（含新增 8/16 位大边界 `PROT_NONE`、16 位预取边界与只读尾段测试）；
- 父侧严格 `isa_audit.x86.verify` 独立审计工作区四档位：`baseline`（`['cmov', 'nopl']`）、`x86_64_v2`（`['cmov', 'nopl', 'popcnt']`）、`baseline+avx2+popcnt`（`['avx', 'avx2', 'cmov', 'nopl', 'popcnt', 'sse']`，零 BMI/LZCNT 泄露）、`x86_64_v3`（`['avx', 'avx2', 'bmi', 'bmi2', 'cmov', 'lzcnt', 'nopl', 'popcnt', 'sse']`），负对照按预期拒绝。

[四核 1,520,640 行原始 CSV、反汇编与 ISA 审计归档](archives.md) (`bitmap_narrow_x86_screen.tar.gz`)。
