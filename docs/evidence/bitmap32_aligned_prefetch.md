# 32 位整段位图压缩与展开：对齐消除跨缓存行写悬崖与界内预取

基线 `7df1e57`（位图实现同 `3c7a4c2`）。针对 `compress_bitmap_into.md` 与 `expand_bitmap_word_count.md` 长期记录的 32 位百万行半密度随机输入在 P 核落后于最强 Highway 对照（压缩 `0.865–0.931×`，展开 `0.866–0.911×`）的问题，本轮基于 Raptor Cove PMU 计数、16 种 64B 对齐扫描与反汇编定位出真实微架构瓶颈，并在保持全部公共契约与 64 位路径零退化的前提下完成拆分优化。

## 根因定位与代码拆分

1. **展开（`src/bitmap_expand_dwords.zig`，由 `src/bitmap_expand.zig` 调用）**：
   - 16 种目标地址 mod 64B 扫描揭示：**逆向 256-bit `vmovdqu` 写入在 14/16 种偏移下跨越 64B 缓存行边界**，令 `cycle_activity.stalls_total` 从 `2.3M` 暴增至 `36.4M`（吞吐从 `0.090` 跌至 `0.133–0.255 ns/row`）。
   - 优化：剥离 `0..7` 项使 `dst + output` 严格 32 字节对齐，再按位图位偏移 `rem == 0` / `rem != 0` 特化（`rem != 0` 先在位图尾端安全剥离最多 1 组以保证 8 字节移位加载严格界内），叠加严格界内逆向 `prefetcht0`（`output >= 160 && input >= 160` 预取 `dst - 144`、`dst - 160`、`src - 144`），全 16 种对齐悬崖彻底抹平（alias 最差 `0.2546 -> 0.0894 ns/row`，disjoint 最差 `0.1407 -> 0.0980 ns/row`）。
2. **压缩（`src/bitmap_compress.zig`）**：
   - PMU 确认 `m1048579-half` disjoint 的核心瓶颈并非 Port-5，而是 L1/L2 读缺失与 RFO 缺失（`2.24M` L1 miss、`825K` L2 miss、`29.8K` RFO miss、`9.28M` `cycles_l2_miss`）。
   - 优化：引入 `compressDwordsBulk` 严格界内两缓存行（`+128`, `+144` dwords）`prefetcht0`（将 L1 miss 降至 `145K` 缩 15×，L2 miss 降至 `37K` 缩 22×，RFO miss 降至 `1.0K` 缩 29×），64 位统一字判断减少 32 位孤立全 1 误判，并仅对 `@sizeOf(T) == 4 and x86.supported(T)` 将 `compressForward` 标为 `@call(.never_inline, ...)` 以消除热循环指针溢出而不扰动 64 位代码生成。
3. **被否决候选（保留归档，不掩盖）**：
   - 8 KiB dword LUT、1 KiB nibble LUT + `vpsrlvd`、并行 popcount、8 行循环、64 行展开、单行 `dst` 预取、`prefetcht1`、`expand` 改用 64 位统一字（退化 `cudf-brotli` 5–12%）以及对 64 位无条件 `never_inline`（退化 E 核 `m131075-sparse` 至 `0.848×`）均在实测中退化并被淘汰。

## 双布局四核复算结果（同 ELF，真实 Highway `cf2ce3b1`）

使用 Clang 21 + Zig 0.16.0（`-fllvm -fomit-frame-pointer -OReleaseFast -mcpu=x86_64_v3`）构建 `primary` 与 `reversed` 两种链接顺序 ELF，在 i9-13900K 空闲 P 核（CPU 6, 12）与 E 核（CPU 18, 20）各跑 3 独立进程 × 24 轮（剔除前 4 轮热身，每核组每布局 `n = 120` 配对轮）。工作区拆分后的实际源码编译对象与实测冻结对象 `.text`（`comp` 5,308 B / `exp` 8,740 B）及 `.rodata`（2,176 B / 4,352 B）**逐字节一致**。下表为父侧从原始 CSV 独立逐轮重算的配对中位数（`> 1.000×` 表示新 Zev 更快；`HWY*` 为同轮最快实测 Highway 适配器）：

### 32 位整段压缩（`compressBitmapInto`）

| 核组 | 用例 | 模式 | primary `HEAD/CAND` | reversed `HEAD/CAND` | primary `HWY*/CAND` | reversed `HWY*/CAND` |
|---|---|---|---:|---:|---:|---:|
| **P (6,12)** | **m1048579-half** | **alias** | **1.442×** | **1.230×** | **1.279×** | **1.103×** |
| **P (6,12)** | **m1048579-half** | **disjoint** | **1.315×** | **1.300×** | **1.146×** | **1.141×** |
| P (6,12) | m131075-half | alias / disjoint | 1.533× / 1.565× | 1.218× / 1.595× | **1.531× / 1.539×** | **1.290× / 1.563×** |
| P (6,12) | m1048579-runs | alias / disjoint | 0.994× / 0.994× | 0.995× / 0.995× | **1.699× / 1.605×** | **1.606× / 1.615×** |
| P (6,12) | chicago | alias / disjoint | 1.049× / 1.235× | 1.033× / 1.227× | **1.261× / 1.359×** | **1.203× / 1.247×** |
| P (6,12) | brotli | alias / disjoint | 0.998× / 1.173× | 0.973× / 1.134× | **1.203× / 1.210×** | **1.157× / 1.111×** |
| **E (18,20)** | **m1048579-half** | alias / disjoint | **1.072× / 1.091×** | **1.071× / 1.090×** | **1.383× / 1.232×** | **1.381× / 1.234×** |
| E (18,20) | m131075-half | alias / disjoint | 1.039× / 1.108× | 1.037× / 1.109× | **1.580× / 1.546×** | **1.578× / 1.549×** |
| E (18,20) | chicago | alias / disjoint | 1.079× / 1.052× | 1.109× / 1.088× | **1.582× / 1.435×** | **1.604× / 1.442×** |
| E (18,20) | brotli | alias / disjoint | 1.166× / 1.118× | 1.171× / 1.128× | **1.567× / 1.411×** | **1.575× / 1.415×** |

### 32 位整段展开（`expandBitmapInto`）

| 核组 | 用例 | 模式 | primary `HEAD/CAND` | reversed `HEAD/CAND` | primary `HWY*/CAND` | reversed `HWY*/CAND` |
|---|---|---|---:|---:|---:|---:|
| **P (6,12)** | **m1048579-half** | **alias** | **1.547×** | **1.535×** | **1.434×** | **1.397×** |
| **P (6,12)** | **m1048579-half** | **disjoint** | **1.018×** | **1.015×** | **1.237×** | **1.231×** |
| P (6,12) | m131075-half | alias / disjoint | 0.906× / 1.009× | 0.902× / 0.985× | **1.670× / 1.818×** | **1.670× / 1.798×** |
| P (6,12) | m1048579-runs | alias / disjoint | 1.001× / 0.998× | 1.001× / 0.997× | **1.598× / 1.862×** | **1.595× / 1.514×** |
| P (6,12) | cudf-chicago | alias / disjoint | 1.169× / 1.447× | 1.155× / 1.188× | **1.866× / 2.105×** | **1.823× / 1.834×** |
| P (6,12) | cudf-brotli | alias / disjoint | 1.005× / 1.560× | 0.995× / 1.506× | **1.578× / 1.790×** | **1.548× / 1.493×** |
| **E (18,20)** | **m1048579-half** | alias / disjoint | **1.121× / 1.040×** | **1.121× / 1.038×** | **1.797× / 1.623×** | **1.796× / 1.626×** |
| E (18,20) | cudf-chicago | alias / disjoint | 1.066× / 1.133× | 1.071× / 1.120× | **1.799× / 1.823×** | **1.806× / 1.815×** |
| E (18,20) | cudf-brotli | alias / disjoint | 1.026× / 1.106× | 1.027× / 1.107× | **1.537× / 1.536×** | **1.595× / 1.521×** |
| E (18,20) | m1048579-runs | alias / disjoint | 0.972× / 0.977× | 0.973× / 0.976× | 1.016× / **0.967×** | 1.016× / **0.963×** |

### 64 位零回归、负例与验证

- **64 位回归检查**：压缩 24 用例 `0.983–1.047×`（`m1048579-half` `0.995–1.004×`），展开 8 用例 `0.995–1.016×`。
- **完整保留负例**：
  - `expand` P 核 `m131075-half alias` 相对旧版 `0.902–0.906×`（该单一长度在 glibc `mmap` 下恰巧 32B 对齐且 `rem == 0`，但新实现仍领先 Highway **1.670×**，且在非对齐偏移下领先旧版 `1.63×`）；
  - `expand` E 核 `m1048579-runs disjoint` 为旧版 `0.976–0.977×`、Highway `0.963–0.967×`（因 32B 对齐后 `rem != 0` 在每 4096 行段边界增加 1 组混合处理）；
  - `compress` P 核 `brotli alias` reversed 为旧版 `0.973×`（仍领先 Highway **1.157×**）。
- **验证与严格 ISA 审计**：
  - `zig build test -Doptimize=ReleaseSafe`、`zig build test-core test-memory -Doptimize=ReleaseFast`、`zig build test-core test-memory -Doptimize=ReleaseSafe -Dcpu=baseline` 全通过（含新增的 32 位预取边界与全 8 种 dword 对齐测试）；
  - 独立大尺寸上下 `mprotect` 保护页测试（160..4099 长度 × 5 偏移 × 贴上下页边，ReleaseSafe/ReleaseFast）与穷举对齐/偏移/模式压测全通过；
  - 仓库 `isa_audit` 确认 `comp.o`（1,385 条指令）与 `exp.o`（2,200 条指令）严格落于 `x86-64-v3`（无 AVX-512，剔除 AVX2 严格拒绝），并确认 `aarch64-linux-musl` / `riscv64-linux-musl` / `wasm32-wasi` 交叉编译通过。

[双布局四核原始 CSV、驱动程序与仓库 isa_audit 归档](archives.md) (`bitmap32_aligned_prefetch_screen.tar.gz`)。
