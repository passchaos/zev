# x86-64 AVX2 `VPGATHER` 显式加速入口（`Block.gatherAvx2`）负向/正向混合证据

## 1. 背景与根因诊断

`f3ca0ad` 之后的 `Block.gather` 在三档位（`baseline`、`x86_64_v2`、`x86_64_v3`）全部走
`for (0..N) |i| if (selected[i]) result[i] = src.ptr[offsets[i]];` 逐 lane 展开，且
`Block.gatherAvx2` 只接受 32 位元素（`chunkWidth` 对 64 位元素直接返回 `null`，任意 64 位
`(T, N)` 组合在实例化时 `@compileError`）。这留下两处缺口：

1. **功能缺口**：`u64/i64/f64` 的 2/4 lane 掩码 gather 完全没有向量入口，即使目标支持 AVX2。
2. **健康度缺口**：`docs/current_gaps.md` 仍记录“gather/scatter 仍有逐 lane 路径”，缺少
   对 `VPGATHER` 在本机（Raptor Cove P 核 + Gracemont E 核）上真实收益的可测量结论。

## 2. 实现与模块化设计

1. **新增 `src/ops/gather_x86.zig`（116 行）**：以 `llvm.x86.avx2.gather.d.d`（`vpgatherdd`）、
   `llvm.x86.avx2.gather.d.q.256`（`vpgatherdq`）与 128 位 `llvm.x86.avx2.gather.d.q` 三条内建
   实现 `gather32`/`gather64`；`chunkWidth` 把 32 位元素的宽度定为 8/4 lane、64 位元素定为
   4/2 lane，`gatherChunked` 用 `@shuffle(bool, ...)` 按 chunk 切分位压缩布尔向量（`@bitCast`
   在 `@Vector(8, bool)` 与 `[2]@Vector(4, bool)` 之间因 8 vs 12 位打包不合法）。
   64 位 2 lane 形式的第 3/4 个索引槽用 `@shuffle` 补齐，遮罩同时置零，因此上位通道既不
   会形成地址也不会污染输出。
2. **显式语义**：`max_elements = 1 << 31` 保证 `usize -> u32` 截断精确（`VPGATHER` 对 32 位
   偏移做符号扩展后再乘元素宽度）；`gather()`（`usize` 偏移，带运行时长度 `assert`）与
   `gatherNarrow()`（已收窄 `u32` 偏移）都保持“非活跃 lane 不形成地址、保留 `fill`”的契约。
3. **`src/block.zig` 保持通用入口可移植**：`Block.gather` **不**自动路由到向量路径，新增
   `pub const gather_avx2_supported: bool` 供调用方在编译期判定，`:gatherAvx2` 语义扩展为
   32 位元素 `N >= 4`、64 位元素 `N >= 2`。

> **关键决定：不把 `VPGATHER` 设成默认路径。** §3 的四核数据表明它在 E 核上是净回归
> （`x86_64_v3` 四核 GM `0.985×`），自动路由会让通用 `gather` 变慢。

## 3. 四核双序同 ELF 实测对照（P 核 `6, 12` + E 核 `18, 20`，8 核函数 × 4 核 = 32 单元/档位）

同一 ELF 内链接 `head_*`（`f3ca0ad` 的逐 lane `Block.gather`）与 `cand_*`（`Block.gatherAvx2`），
四核正反交替 16 轮取中位数，`len = 1024`、`iters = 20000`，24 份原始 CSV（216 行）独立重算。
`x86_64_v2` 与 `baseline` 无 AVX2，`gather_avx2_supported == false`，两臂编译为同一标量循环，
因此这两档位的 `≈1.00×` 是**编码等价性对照**而非优化幅度。

### 3.1 三档位汇总

| 档位 | P 核 GM `HEAD/Cand` | E 核 GM `HEAD/Cand` | 4 核 GM `HEAD/Cand` |
|---|---:|---:|---:|
| **`x86_64_v3`** | **2.024×** | **0.479×** | **0.985×** |
| `x86_64_v2` | `0.996×` | `1.000×` | `0.998×` |
| `baseline` | `0.994×` | `1.000×` | `0.997×` |

### 3.2 逐核函数明细（`x86_64_v3`，`HEAD/Cand` 越大越慢）

| 核函数 | P6 | P12 | E18 | E20 | 4 核 GM |
|---|---:|---:|---:|---:|---:|
| `gather_u32x8` | **2.99×** | **2.97×** | 0.72× | 0.72× | 1.47× |
| `gather_i32x8` | **2.95×** | **2.95×** | 0.72× | 0.72× | 1.46× |
| `gather_f32x8` | **2.83×** | **2.84×** | 0.67× | 0.67× | 1.38× |
| `gather_u32x4` | **1.83×** | **1.83×** | 0.48× | 0.48× | 0.94× |
| `gather_i64x4` | **1.83×** | **1.83×** | 0.41× | 0.41× | 0.86× |
| `gather_u64x4` | **1.83×** | **1.83×** | 0.40× | 0.41× | 0.86× |
| `gather_f64x4` | **1.50×** | **1.50×** | 0.39× | 0.39× | 0.76× |
| `gather_u64x2` | **1.23×** | **1.23×** | 0.26× | 0.26× | 0.56× |

结论：8 lane 32 位形态在 P 核接近 3× 上限（`vpgatherdd ymm` 每轮 8 次加载摊薄为单指令），
lane 数越少摊销越差，Gracemont 的 gather 微码是纯串行化路径，因此 E 核全线亏损。

## 4. 四档位严格 ISA 审计、负向自检与 QEMU 保护页

1. **`tools/check_gather_codegen.py` 四档位审计**（`tests/gather/codegen.zig` 导出 22 个符号：
   11 个 `g_explicit_*` + 11 个 `g_portable_*`，见 `gather_x86.tar.gz` 内 `isa_audit.json`）：
   - `baseline`：22 函数 / 2,136 条指令 / **0** gather — 仅 `['cmov', 'cx8', 'fxsr', 'mmx', 'nopl', 'sse', 'sse2', 'x87']`，**PASS**。
   - `x86_64_v2`：22 函数 / 2,084 条指令 / **0** gather — 仅加 `['popcnt', 'sse3', 'sse4_1', 'sse4_2', 'ssse3']`，**PASS**。
   - `baseline+avx2+popcnt`：22 函数 / 1,270 条指令 / **12** gather — 仅 `['avx', 'avx2', 'cmov', 'cx8', 'fxsr', 'mmx', 'nopl', 'popcnt', 'sse', 'sse2', 'sse3', 'sse4_1', 'sse4_2', 'ssse3', 'x87']`，**PASS**。
   - `x86_64_v3`：22 函数 / 1,270 条指令 / **12** gather — 仅加 `['bmi', 'bmi2', 'cx16', 'f16c', 'fma', 'lzcnt', 'movbe', 'sahf', 'xsave']`，**PASS**。
   - 三条内置不变式：`g_portable_*` 在任何档位都不得出现 gather 指令、`g_explicit_*` 在 AVX2
     档位必须保留 `VPGATHER`、所有导出必须是零 `callq` 叶子。
   - 2 项负向自检按预期拒绝：`baseline+avx2+popcnt` 与 `x86_64_v3` 的目标文件在
     `baseline` 特征集下审计均失败。
   - `x86_64_v3` 目标文件实际指令：6× `vpgatherdd`（含 `xmm`/`ymm` 形态）+ 4× `vpgatherdq`，
     与 8 个 AVX2 可达导出 + `u32x16` 双 chunk 拆分完全吻合。
2. **QEMU 8.2.2 保护页验证**（`tests/gather_guard_pages.zig` 覆盖前导/尾随 `PROT_NONE` 与
   充足 `PROT_READ` 后缀，10 种类型 × `N = 4/8/16`，并对显式入口逐 `(T, N)` 复测）：
   - `-mcpu=x86_64_v3` on `-cpu Haswell`：**48/48 全部通过**
   - `-mcpu=x86_64_v2` on `-cpu Nehalem`：**46/46 通过**（2 项 AVX2 专属跳过）
   - `-mcpu=baseline` on `-cpu qemu64`：**46/46 通过**（2 项 AVX2 专属跳过）
3. **主工作区单测**：`src/core_tests.zig` 170/170 通过于 `x86_64_v3`，`168 passed; 2 skipped` 于
   `x86_64_v2` 与 `baseline`；新增 “gather covers 64-bit lanes, wider vectors, and the explicit
   32-bit offsets” 与 “gather falls back to scalar when the source cannot be narrowed to 32-bit
   offsets”，并补 `i64 × 4` 显式入口的位精确对照（含 `minInt/maxInt`、`f64` NaN 与 `-0.0` 载荷）。

## 5. 结论与后续

- **正向**：`Block.gatherAvx2` 现在是覆盖 32 位（4/8 lane）与 64 位（2/4 lane）的完整显式入口，
  P 核 8 lane 32 位达 **2.83–2.99×**，64 位 4 lane 达 **1.50–1.83×**，且零 `callq`、零越界访问。
- **负向（保留）**：`VPGATHER` 在 Gracemont E 核上全线亏损（8 lane 32 位 `0.67–0.72×`，
  64 位 2 lane `0.26×`），四核合计 `0.985×`，因此 **不进入通用 `Block.gather` 默认路径**，
  仅作为显式 opt-in 暴露，并由 `gather_avx2_supported` 在编译期判定。
- **仍待完成**：`Block.scatter` 依旧逐 lane（AVX-512 `vpscatter*` 在 AVX2 上无对应指令，
  而 `VEXTRACTPS`/逐 lane 存储在重复索引有序写入语义下无收益），`docs/current_gaps.md`
  已同步为“scatter 仍逐 lane”。
