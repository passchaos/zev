# x86-64 饱和加减、扩宽乘法、高半乘与 64 位整数均值原语优化（`src/ops/arith_x86.zig`）

## 1. 背景与模块化实现

在 `baseline` / `x86_64_v2` / `x86_64_v3` 上对 `Block` 整数算术原语做全量反汇编排查发现：
- `baseline`（纯 SSE2）：`wideningMul(i32 -> i64)` 膨胀至 74 条指令、`saturatingSub(i64)` / `saturatingAdd(i64)` 达 59–71 条指令（模拟 64 位比较）、`mulHigh(i32)` 达 42 条指令、`averageFloor`/`averageCeil(i64)` 达 30 条指令。
- `x86_64_v2` / `x86_64_v3`：`wideningMul(u16/i16 -> u32/i32)` 走 `pmov*xwd` + 慢 2-uop `pmulld`/`vpmulld`；`saturatingAdd`/`Sub(i64)` 走 2–3 条 `pcmpgtq`/`vpcmpgtq`。

新增内聚模块 **`src/ops/arith_x86.zig`（344 行）** 与就近测试 **`src/ops/arith_tests.zig`（289 行）**，并在 `src/ops.zig`、`src/ops/integer.zig` 与 `src/ops/numeric_x86.zig`（SSE4.1-only `blendv` 收尾）仅接入经四核实测严格胜出的 **24 项 `(profile, op)`**，其余 **13 项中性或回退候选全部拒绝并留在 HEAD/LLVM**（完整记录见归档内 `DECISIONS.md`）。

核心恒等式：
- 有符号 `satAdd`/`satSub`（`i64`/`i32`）：`SSE4.2+` 单条比较 `(a > sum) ^ b` / `(diff > a) ^ b` + `bound = maxInt +% (a >>_u (W-1))` + 单条 `blendvpd`/`blendvps`；纯 SSE2 用零比较位溢出公式 `(~(a^b)) & (a^sum)` / `(a^b) & (a^diff)` + `pshufd $0xf5; psrad $31` 广播最高位。
- 无符号 `satAdd`/`satSub(u64)`（纯 SSE2）：零比较进位/借位 `(a & b) | ((a | b) & ~sum)` 与 `(~a & b) | (~(a ^ b) & diff)` + `broadcastMsb64Sse2`。
- `wideningMul`：`i32->i64`（纯 SSE2）`pmuludq` 减共享符号修正 `((sign(a)&b) +% (sign(b)&a)) << 32`；`i8->i16`（纯 SSE2）`pmulhw(a<<8, b<<8)` 与 `pmulhw(a&0xff00, b&0xff00)`；`u16/i16->u32/i32`（`v2`/`v3`）`pmullw + pmulh(u)w + punpck` 绕开 2-uop `pmulld`。
- `mulHigh(i32)`（纯 SSE2）复用共享符号修正 + `pmuludq` + `shufps`；`averageFloor`/`Ceil(i64)`（纯 SSE2）用 `(x >>_u 1) | (x & minInt)` 零 shuffle 算术右移 1 位。

## 2. 独立重算的四核同 ELF 性能证据（P 核 `6, 12` + E 核 `18, 20`，18 轮正反双序中位数）

原始 CSV（`bench_{baseline,x86_64_v2,x86_64_v3}.csv`、`summary.csv`）、`DECISIONS.md` 与 `isa_audit*.json` 归档于 [arith_x86.tar.gz](arith_x86.tar.gz)。下表由主代理直接按保守基线 `min(head_a, head_b)` 独立重算：

- **A/A 对照**：`baseline` GM `0.9902`（中位偏差 `0.24%`）、`x86_64_v2` GM `1.0013`（`0.64%`）、`x86_64_v3` GM `0.9981`（`0.02%`）；少数未改动算子的单核偏差（如 v3 `satSub_u32`、v2 `mulHi_i32`/`wMul_i32_i64`/`wMul_i8_i16`、baseline `mulHi_u32`/`wMul_i16_i32`）均经反汇编验证与 HEAD **逐指令一致**（代码布局效应）。
- **全部 24 项已上线算子 0 回归**（24 项整体 4 核 GM **1.264× HEAD**；全 22 算子表含未改动项保守 GM：`baseline 1.161×`、`v2 1.041×`、`v3 1.036×`）：

### 2.1 `baseline`（10 项上线，上线子集 4 核 GM **1.411×**）

| 算子 | 4 核保守 `HEAD/Cand`（P / E） | `bestHW/Cand` | `Fearless/Cand` |
|---|---:|---:|---:|
| `satSub_i64` | **2.314×**（2.270 / 2.359） | **1.069×** | **1.033×** |
| `wMul_i8_i16` | **1.790×**（2.251 / 1.424） | **1.197×** | **1.027×** |
| `wMul_i32_i64` | **1.784×**（1.742 / 1.826） | **1.333×** | **1.527×** |
| `satAdd_i64` | **1.754×**（1.707 / 1.802） | **1.069×** | 0.939× |
| `satSub_u64` | **1.311×**（1.363 / 1.261） | **1.483×** | 0.779×* |
| `satAdd_u64` | **1.272×**（1.299 / 1.246） | **1.454×** | 0.751×* |
| `avgF_i64` | **1.119×**（1.172 / 1.069） | — | — |
| `avgC_i64` | **1.115×**（1.161 / 1.071） | **1.112×** | — |
| `mulHi_i32` | **1.102×**（1.089 / 1.115） | **1.684×** | — |
| `satAdd_i32` | **1.029×**（1.003 / 1.057） | **1.103×** | **1.042×** |

*注：Fearless 在 SSE2 `u64x2` 上退化为标量 GPR `addq/subq+cmovbq`，在直接内存到内存微基准上更快但破坏向量寄存器内流水线；Zev 保持纯 SSE2 无 XMM↔GPR 跨域。

### 2.2 `x86_64_v2`（9 项上线，上线子集 4 核 GM **1.154×**）
- `wMul_u16_u32`：**1.546×**（P 1.629 / E 1.468；bestHW `0.999×`、FS `1.079×`）
- `wMul_i16_i32`：**1.450×**（P 1.633 / E 1.287；bestHW `1.001×`、FS `0.938×`）
- `satSub_i64`：**1.119×**（P 1.100 / E 1.138；bestHW `1.068×`、FS `1.084×`）
- `satSub_i32`：**1.095×**（P 1.022 / E 1.174；bestHW `1.054×`、FS `1.056×`）
- `satAdd_i64`：**1.055×**（P 1.050 / E 1.060；bestHW `1.060×`、FS `1.073×`）
- `minNumber`/`maxNumber`（`f32`/`f64`，严格 IEEE-754-2019 语义，对比组为更弱的 IEEE-754-2008 语义）：**1.042×–1.052×**

### 2.3 `x86_64_v3`（5 项上线，上线子集 4 核 GM **1.197×**）
- `wMul_u16_u32`：**1.437×**（P 1.783 / E 1.157；bestHW `0.968×`、HwyG `1.511×`）
- `wMul_i16_i32`：**1.361×**（P 1.588 / E 1.166；bestHW `0.951×`、HwyG `1.436×`）
- `satSub_i64`：**1.131×**（P 1.127 / E 1.135；bestHW `1.051×`）
- `satSub_i32`：**1.067×**（P 1.054 / E 1.081；bestHW `1.055×`、FS `1.176×`）
- `satAdd_i64`：**1.029×**（P 0.978 / E 1.081；bestHW `1.068×`、FS `1.007×`）

## 3. 保留的 13 项负结果（详见归档 `DECISIONS.md`）
`satAdd/Sub(u64)` on v2/v3（0.65–0.85×）、`satAdd(i32)` on v2/v3（0.95–0.99×）、`satSub(i32)` on baseline（0.98×）、`satAdd/Sub(u32)` 全档、`wideningMul(i32->i64)` on v2/v3、`wideningMul(u32->u64)` 全档、`wideningMul(i16/u16)` on baseline、`wideningMul(i8->i16)` on v2/v3（0.67–0.92×）、`wideningMul(u8->u16)` 全档、`mulHigh(i32)` on v2/v3、`mulHigh(u32)` 全档、`averageFloor/Ceil(i64)` on v2/v3、`minNumber/maxNumber` on baseline/v3（0.84× on v3）全部保留 HEAD/LLVM。

## 4. 验证门禁
- **单测**：`arith`（10/10，含 2..64B 边界矩阵、65,536 组 8-bit `wideningMul` 穷举、10 万随机向量与编译期等价）与 `extended`（22/22）在 `baseline` / `x86_64_v2` / `x86_64_v3` 及 `-fno-llvm` 全部通过；QEMU `qemu64` / `Nehalem` / `Haswell` 执行 `arith` 均 **10/10 通过**。
- **四档位真实 `iced_x86` ISA 审计**：`baseline`（512 条）、`x86_64_v2`（390 条）、`baseline+avx2+popcnt`（243 条）、`x86_64_v3`（243 条）全部 **PASS**、`0` `call`，负向 `v3-as-baseline` 自检按预期拒绝。
