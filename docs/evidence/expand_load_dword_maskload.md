# 32 位精确前缀展开：单表 `VPMASKMOVD` + 4 KiB 页边守卫

基线 `21c6c99`。针对 `expand_load_dword_fill.md` 留下的 32 位 `Block(u32/i32/f32, .{ .fixed = 8 }).expandLoad` 在 P 核 4,096 块 50% 随机位图（`density-4-long`）上落后 Highway `MaskedLoad+Expand`（`0.591–0.597×`）的问题，本轮将 `src/ops/expand_x86.zig::loadDwords` 替换为单张 2 KiB 控制表 + 页边守卫 `VPMASKMOVD` + `VPBLENDD $0x80` + `VPERMD` 实现（新增 `src/intrinsics/x86_avx2.zig::maskloadDwords`，`.rodata` 零增长）。

## 契约核验与根因修复

1. **严格精确前缀契约**：`tests/guard_pages.zig` 构造了 `src.len == 8` 但 `src[count..8]` 落入 `PROT_NONE` 的后缀守卫，且基准驱动传入精确切片 `src[0..count]`，因此不能按 `src.len >= 8` 做无掩码 32B 加载。
2. **消除 `count < 4` 误预测并兼顾 E 核与 QEMU 8.2.2**：
   - 旧实现在 50% 随机位图上对 `count < 4`（36.7% / 62.6%）产生严重分支误预测。
   - 单张 2 KiB 表 `dword_maskload_controls` 经一条 `VPMOVSXBD` 同时生成 `VPMASKMOVD` 符号位掩码（`0..count-1` 置位）与 `VPERMD` 重排索引（有效 lane 取 rank，空槽取 lane 7），彻底免除热路径 `popcnt`；纯 Zig `@select` 落为单条 `VPBLENDD $0x80` 将 `fill` 写入未使用的 lane 7，再由单条 `VPERMD` 同步完成展开与填充。
   - 增加 `(@intFromPtr(src.ptr) & 4095) > 4096 - 32` 守卫（仅 0.78% 地址落入独立无外部符号的冷函数 `loadDwordsPageEdge`），保证 `VPMASKMOVD` 32B 窗口永不跨入下一页 `PROT_NONE`，同时修复了裸 `VPMASKMOVD` 在 CI QEMU 8.2.2 (`-cpu max,enforce`) 页边段错误与硬件故障抑制微码停顿。
   - 通过 `switch (bits)` 将 `0`/`255` 标记为 `@branchHint(.unlikely)`，令 254 种混合掩码直落执行。
3. **被否决方案**：`triple_ddup`/`triple_hps`（P 核仍 `0.970×` 落后 Highway 且退化 E 核）、`branchless_7x4`（`0.60–0.96×`）、无守卫 `maskmov_raw`（QEMU 8.2.2 段错误）、单分支 `bits +% 1 <= 1`（退化 E 核空/满掩码至 `0.859×`）、`lane0` 负偏移加载、以及 `bits == 255` 直落布局均实测淘汰。

## 四核双布局独立重算结果（同 ELF，真实 Highway `cf2ce3b1`）

使用 `expand_load/dword-fill-head.tar.gz` 同一同 ELF 基准（`previous_a`/`previous_b` 为 `21c6c99` 真实 A/A，`highway` 为 `LoadN+Expand`，`highway_masked` 为 `MaskedLoad+Expand`），在 i9-13900K 空闲 P 核（CPU 6, 12）与 E 核（CPU 18, 20）各跑正反两种链接顺序 × 3 进程 × 50 轮（每核每布局 `n = 150` 配对样本；全 72 组 `AA = 0.997–1.000`）。当前工作区源码编译对象与实测对象 `.text`（285 B）和 `.rodata`（2,048 B）**逐字节一致**。下表为父侧从原始 CSV 独立逐轮重算的配对中位数范围（`> 1.000×` 表示新 Zev 更快，`HW*` 为同轮最快实测 Highway）：

| 形状 | P 核 (6,12) `HEAD/cand` | P 核 (6,12) `HW*/cand` | E 核 (18,20) `HEAD/cand` | E 核 (18,20) `HW*/cand` |
|---|---:|---:|---:|---:|
| **`density-4-long`（4,096 块 50% 随机）** | **1.064–1.709×**（10/12 无节流进程 1.61–1.71×） | **1.003–1.188×**（无节流 1.158–1.188×） | **1.536–1.598×** | **2.123–2.126×** |
| `date_col`（真实 cuDF） | **1.226×** | **1.113–1.244×** | **1.029×** | **1.741–1.776×** |
| `date_col_2`（真实 cuDF） | **1.297×** | **1.214–1.299×** | **1.068–1.115×** | **1.854–1.883×** |
| `null_pages`（空页列） | **1.067–1.102×** | **1.089–1.139×** | 0.999–1.001× | **1.375–1.400×** |
| `density-1` | **1.069–1.070×** | **1.096–1.121×** | **1.103–1.160×** | **1.499–1.514×** |
| `density-4`（256 块） | **1.351–1.354×** | **1.200–1.205×** | 0.957–1.005× | **1.821–1.844×** |
| `density-7` | **1.093–1.140×** | **1.173–1.186×** | 0.975–1.030× | **1.656–1.759×** |
| `density-0`（全空） | 0.999× | **0.834–0.835×** | 0.999–1.000× | 0.999–1.000× |
| `density-8`（全满） | **0.835–0.836×** | 1.000× | 1.000× | 0.999–1.000× |

### 负条件、验证与严格 ISA 审计

- **公开保留的负条件**：
  - P 核纯全空 `density-0` 与 `21c6c99` 持平（`0.999×`），相对 Highway 为 `0.834–0.835×`（1.11 ns vs 0.93 ns）；
  - P 核纯全满 `density-8` 与两个 Highway 适配器完全持平（`1.000×`），因将直落路径交给 254 种混合掩码，相对旧版 `0.928 ns` 为 `0.835–0.836×`（1.11 ns）；
  - E 核 256 块 `density-4` 在正向布局相对旧版 `0.957–0.960×`（反向 `0.998–1.005×`），相对 Highway 仍高达 **1.821–1.844×**；
  - 反向布局 CPU 6 `density-4-long` 有 2/3 进程触发 Linux 128 KiB L2 分配平台（汇总仍 `1.003×` vs HwyM、`1.064×` vs HEAD），其余 10/12 P 核进程稳定在 `1.158–1.262×` vs HwyM。
- **验证与 ISA**：
  - `zig build test -Doptimize=ReleaseSafe`、`zig build test-core test-memory -Doptimize=ReleaseFast`、`zig build test-core test-memory -Doptimize=ReleaseSafe -Dcpu=baseline` 全通过；
  - **`qemu-x86_64-static -cpu max,enforce`**（QEMU 8.2.2）下完整 21/21 `tests/guard_pages.zig` 在 `ReleaseSafe` 与 `ReleaseFast` 均全部通过；
  - 仓库 `isa_audit` 确认 `probe-v3.o`（147 条指令）仅需 `['avx', 'avx2', 'popcnt']`（无 AVX-512，剔除 AVX2 严格拒绝）；`aarch64-linux-musl`、`riscv64-linux-musl`、`wasm32-wasi`、`x86_64-windows-gnu`、`x86_64-macos` 交叉编译通过。

[四核双布局原始 CSV、汇编与仓库 isa_audit 归档](archives.md) (`expand_load/dword-maskload-screen.tar.gz`)。
