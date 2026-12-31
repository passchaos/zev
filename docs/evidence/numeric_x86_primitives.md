# x86-64 数值与整数原语快路径：`roundTiesEven`、`averageCeil/Floor`、`floatToIntSat`、`minNumber/maxNumber`

基线 `f5967ea`（原语逻辑同 `f209890`）。面向全库热原语静态审计暴露的 4 组高指令数标量/通用降级，新增内聚模块 `src/ops/numeric_x86.zig`（405 行）并在 `src/ops/integer.zig`、`src/ops/numeric.zig`、`src/ops.zig` 以 `!@inComptime()` + 精确 x86 特性门控（`sse2`/`sse4_1`/`avx`/`avx2`）接入，同时在 `src/ops/extended_tests.zig` 补全 65,536 组 `u8`/`i8` 穷举均值、11×11 `minNumber`/`maxNumber` 有符号零/sNaN/规范 qNaN 矩阵及硬件宽度 `comptime` 单测。

## 关键实现与语义契约守护

1. **`roundTiesEven` (`f32`/`f64`)**：实测 i9-13900K 上 `VROUNDPS/VROUNDPD $0x8` 会将 sNaN 静默化（`0x7f812345 -> 0x7fc12345`），故用 `vroundps/pd $0x8` + `vcmpord` + `vblendvps/pd` 回填原位模式，在严格保住 Zev 的 sNaN 逐位契约、`-0.0`/`+0.0` 与 `±inf` 的前提下将 v3 独立指令数从 **27→7**（体指令 **23→3**）。
2. **`averageCeil` / `averageFloor` (`u8`/`u16`/`i8`/`i16`)**：接入 `llvm.x86.avx2.pavg.b`/`.w` 与 `llvm.x86.sse2.pavg.b`/`.w`；无符号 `averageCeil` 单体指令（11/10→5），无符号 `averageFloor` 为 `~pavg(~a, ~b)`，有符号 `i8`/`i16` 用符号位偏置 `^ 0x80`/`^ 0x8000`（`averageFloor` 用 `0x7f`/`0x7fff` 等价反相偏置）。
3. **`floatToIntSat` (`f32->i32/u32/u8/u16`, `f64->i32/u32/i64/u64`)**：基于 `VCVTTPS2DQ`/`VCVTTPD2DQ`/`VMAXPS/PD` 与 AVX2 `VPSRLVQ/VPSLLVQ`（`f64->u64x4` 从 53→19 指令）的纯向量饱和转换，保持精确开上界与 `NaN -> 0`。
4. **`minNumber` / `maxNumber` (`f32`/`f64`)**：实测 `llvm.minimumnum` 在 x86-64 上违反 `minNumber(-0.0, +0.0) == -0.0` 契约，改用零 `vblendv` 的双向 `vmin`/`vmax` + `vcmpord`/`vcmpunord` 按位组合（v3 17→15 指令且去 `vblendv`；baseline 64→36/38 指令）。

## 四核 31,680 行原始样本独立重算结果（CPU 6, 12, 18, 20 × 3 进程 × 24 轮）

同 ELF 链接旧版 HEAD、候选与 A/A 控制（`aa` 为候选第二份链接拷贝），以及 pinned Highway `cf2ce3b1`（Clang 21 + GCC 13）。由父侧直接从 `bench_raw.csv` 逐轮配对独立重算（`HW*` 为 `min(hwy_clang, hwy_gcc)`，比值 `>1.0×` 表示候选更快）：

| 用例 | P 核 `HEAD/cand` | P 核 `HW*/cand` | E 核 `HEAD/cand` | E 核 `HW*/cand` | 契约说明 |
|---|---:|---:|---:|---:|---|
| `round_f32x8` / `round_f64x4` | **6.856× / 5.971×** | 0.479× / 0.482× | **5.517× / 5.517×** | 0.376× / 0.376× | Highway 单 `vround` 静默化 sNaN；Zev 保留 sNaN 原位 |
| `avgceil_u8x32` / `u16x16` | **2.282× / 2.192×** | **0.997× / 1.083×** | **2.368× / 2.027×** | **1.000× / 1.000×** | 同硬件 `vpavgb`/`vpavgw` |
| `avgfloor_u8x32` / `u16x16` | **1.177× / 1.015×** | **1.005× / 1.010×** | **1.365× / 1.132×** | **1.001× / 1.001×** | 同契约 |
| `avgfloor_i8x32` / `i16x16` | **1.444× / 1.008×** | **1.674× / 1.005×** | **1.920× / 1.098×** | **1.962× / 1.096×** | 同契约 |
| `avgceil_i8x32` / `i16x16` | **1.669× / 1.333×** | 0.987× / 0.986× | **2.401× / 1.502×** | **0.999× / 1.000×** | 同契约 |
| `avgfloor_u16x8` | **0.923×** | 0.995× | **1.306×** | **1.002×** | 128 位 `vpxor` 内存操作数在 Golden Cove 拆微指令（与 Clang Highway 齐平），E 核 +30.6% |
| `f32_i32_x8` / `f32_u32_x8` | **2.558× / 1.719×** | 0.973× / **1.536×** | **3.287× / 1.563×** | **1.352× / 1.598×** | Zev 严格 `NaN -> 0` |
| `f64_i64_x4` / `f64_u64_x4` | **1.445× / 3.430×** | 0.830× / **1.086×** | **1.743× / 1.993×** | **1.306× / 1.184×** | Zev 严格 `NaN -> 0` |
| `min/maxnum` (`f32x8`/`f64x4`) | **1.826–1.851×** | 0.491–0.499× | **2.664–2.672×** | 0.580–0.581× | Highway 不保 `-0.0` 与双 NaN 规范 qNaN |
| **全 22 项几何均值** | **1.861×** | — | **2.134×** | — | A/A(`cand/aa`): P `[0.974, 1.004]`, E `[0.999, 1.060]` |

## 验证与严格 ISA 审计

- 工作区通过 `zig build test`（ReleaseSafe）、`test-core`（ReleaseFast、`-Dcpu=baseline`、`-Dcpu=x86_64_v2`）与 `test-aarch64-compile` / `test-riscv64-compile` / `check-cross`；
- 父侧严格 `tools/isa_audit/x86.py::verify` 对工作区 13 个代表导出符号独立验证：
  - `baseline`：13 函数 590 指令，observed `['sse', 'sse2']`（0 违规）；
  - `x86_64_v2`：13 函数 335 指令，observed `['sse', 'sse2', 'sse3', 'sse4_1']`（0 违规）；
  - `x86_64_v3`：13 函数 154 指令，observed `['avx', 'avx2']`（0 违规），且负对照（v3 对象按 baseline 审计）按预期拒绝。

[四核原始 CSV、反汇编与 ISA 审计归档](archives.md) (`numeric_x86_primitives_screen.tar.gz`)。
