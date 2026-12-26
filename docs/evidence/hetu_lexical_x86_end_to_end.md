# x86-64 冻结 Clef-Flash Hetu 词向量 Plan 留出复验与完整准备请求集成

## 1. 背景与修复

既有 [hetu_lexical_calibration.md](hetu_lexical_calibration.md) 与 [hetu_lexical_integration.md](hetu_lexical_integration.md) 仅包含 Apple M5 Pro（AArch64）数据。在 `103dbfc`（32 列守卫精确倒数 `lexical_wide.zig`）与 `fc75ad0`（三步精确 Markstein FMA `lexical_short`/`lexical_tiles`）落地后，本批在 i9-13900K（Raptor Cove P 核 6 + Gracemont E 核 18）上完整执行两条生产级端到端验证链路，并修复两处回放阻塞：

1. **`bench/comparison/lexical_trace.zig:41`**：`103dbfc` 为 `lexical_verify.equal` 增加第三参数 `token_len: usize` 时未同步在 `-Dcomparison-lexical-replay` 编译门控下的 `lexical_trace.zig` 传入 `option.count`；补齐后全 15 模式通过真实 Hetu `949cc32b` `lexical.means` 交叉核对（86,016 个有限 `f32` 输出逐位一致）及全 12 个 `CRITICAL` 形状（`verified_inputs = 8580`）校验。
2. **`tools/benchmark_hetu_integration.py`**：补齐 Linux `x86_64` 主机支持（读取 `/proc/cpuinfo` 型号信息，并在 Linux `x86_64` 上对 `original`/`zev`/`observed`/`withdrawn` 对称采用 `-Dcpu=x86_64_v3` 以避开原版 Zig 0.16 `compiler_rt.__floatuntitf` 的 `tzcntq` BMI 依赖，保留 macOS AArch64 `-Dcpu=baseline` 原行为不变）。

完整原始样本包（含 `cal_p6`、`cal_e18` 的 `samples.tar.gz` 与 `int_p6`、`int_e18` 的 `samples.ndjson.gz`）归档于 `hetu_lexical_x86_end_to_end.tar.gz`，且 `cal_p6`、`cal_e18` 与既有 Apple M5 Pro 归档均通过官方 `tools/check_hetu_lexical_calibration.py` 校验。

## 2. 冻结 Clef-Flash 留出复验（`tools/calibrate_hetu_lexical.py`）

- **固定外部版本**：Hetu `949cc32baf7768f35dd3843fbb4dca068ddcf122`、Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`、Fearless SIMD `a0fac979d4c859921e0b337496445494cc1167a6`。
- **产物体积与严格独立消费程序 ISA 审计（`instruction_audit.json`）**：
  - `zev-lexical-size-direct`：`373,257` B（`Plan=0 B`），审计 **PASS**（对象 `8,199` 指令，链接 `317` 函数 / `91,323` 指令，`xgetbv=0`）；
  - `zev-lexical-size-runtime`：`431,049` B（`+57,792` B，`Plan=216 B`，选中 `.x86_v3` `fixed8`），审计 **PASS**（对象 `base 8,199` + `x86_v3 1,813` 指令；`probe_guard={xgetbv:1, guarded_edges:1}`；低档位负向 BMI 检查通过）；四个阈值的内核对象摘要 100% 一致。
- **训练集选档（12 个选项）**：P 核 6 与 E 核 18 均选中 `prefer_from = 0`（相对基线 `1.9064×` / `1.3392×`）；最快合法参考均为 Zev 自身内联路径（P 核 `native_inline`、E 核 `fixed8_inline`，均超越所有 Highway/Fearless 模式）。

### 五进程独立留出集结果（9 个 Clef-Flash 选项，4,096 列，五进程中位数的中位数）

| 路径 | P 核 6 中位 (µs) | P 核相对最快 Highway | P 核相对最快 Fearless | E 核 18 中位 (µs) | E 核相对最快 Highway | E 核相对最快 Fearless |
|---|---:|---:|---:|---:|---:|---:|
| Zev `native_inline`（Markstein FMA） | **46.262** | **1.573×** | **2.388×** | 117.087 | **1.073×** | **2.148×** |
| Zev `native_fixed8`（`lexical_wide`） | **46.520** | **1.564×** | **2.375×** | 116.019 | **1.083×** | **2.167×** |
| Zev `plan_available`（`.x86_v3` Plan） | **46.875** | **1.552×** | **2.357×** | **115.873** | **1.085×** | **2.170×** |
| Zev `plan_planned`（`prefer_from=0`） | **46.902** | **1.551×** | **2.356×** | **115.914** | **1.084×** | **2.169×** |
| Zev `specialized_object`（C-ABI 直调） | **48.166** | **1.511×** | **2.294×** | **115.842** | **1.085×** | **2.171×** |
| Zev `fixed8_inline`（纯 SSE2） | 92.809 | 0.784× | **1.191×** | **116.897** | **1.075×** | **2.151×** |
| Zev `plan_baseline`（纯 SSE2） | 90.825 | 0.801× | **1.217×** | 163.158 | 0.770× | **1.541×** |
| **Highway 最快档**（P6 `native` / E18 `dynamic`） | 72.756 | — | — | 125.686 | — | — |
| Highway 另一 AVX2 档 | 73.279 | — | — | 126.315 | — | — |
| Highway `static`（SSE2） | 128.289 | — | — | 208.711 | — | — |
| **Fearless `dynamic`（最快）** | 110.489 | — | — | 251.443 | — | — |
| Fearless `static`（SSE2） | 165.075 | — | — | 318.969 | — | — |

- **配对加速比与 95% 置信区间（2,000 次 bootstrap）**：
  - `plan_planned` 相对最快 Highway：**P 核 6 `1.5495× [1.5484, 1.5539]`**，**E 核 18 `1.0774× [1.0762, 1.0843]`**（甚至纯 SSE2 `fixed8_inline` 在 Gracemont E 核上也以 `1.0749× [1.0723, 1.0775]` 快于 AVX2 Highway）。
  - `plan_planned` 相对最快 Fearless：**P 核 6 `2.3539× [2.3473, 2.3561]`**，**E 核 18 `2.1727× [2.1674, 2.1877]`**。
  - 策略决定：相对 `plan_baseline` 加速 **P 核 `1.9349×` / E 核 `1.4076×`**；相对训练选中的 Zev 自家内联最快参考为 `0.9864×`（P6）与 `1.0033× [0.9999, 1.0085]`（E18），且 `4096:1:128` 等单 token 形状上 `lexicalMeans` 的位移动快速路径快于 `fixed8` 的 `f64` 累加路径（但 `fixed8` 仍领先 Highway `1.31×/2.60×`），因此与 Apple M5 Pro 一致维持 `eligible: false`，不修改默认库策略。
- **12 个预先指定的关键形状几何均值**：`plan_planned` 在 P 核 6 达 **1.465× bestHW（11/12 胜）/ 2.167× bestFS（12/12 全胜）**，在 E 核 18 达 **1.214× bestHW（10/12 胜）/ 1.912× bestFS（11/12 胜）**；`native_inline`（Markstein FMA）在 P 核与 E 核分别达 **1.887× / 1.657× bestHW（两核均 12/12 全胜）**。

## 3. Hetu 四个完整准备请求的生产接入实测（`tools/benchmark_hetu_integration.py`）

在隔离拷贝的 Hetu `949cc32b` 生产入口 `lexical.means` 中对称以 `-Doptimize=ReleaseFast -Dcpu=x86_64_v3` 构建原版 `@Vector(8, f64)` 循环、Zev `.direct` `fixed8`（`+8,272` B `.text`）与编译期开关撤销版（`+0` B `.text`），24 轮正反轮转 × 每次采样 128 轮完整请求，前后逐位校验全部 21 个选项（86,016 个 `f32` 元素），最终消费程序 `instruction_audit.json` 在两核均 **PASS**（`xgetbv=0`）：

| 准备请求 | 选项数 | P6 原版 (µs) | P6 Zev `.direct` (µs) | P6 配对加速（95% CI） | E18 原版 (µs) | E18 Zev `.direct` (µs) | E18 配对加速（95% CI） |
|---|---:|---:|---:|---:|---:|---:|---:|
| `choice_noul_score` | 8 | 71.011 | **42.870** | **1.640×** `[1.628, 1.685]` | 175.718 | **107.017** | **1.638×** `[1.632, 1.641]` |
| `fallback_and_overrides` | 4 | 25.748 | **16.058** | **1.607×** `[1.590, 1.630]` | 61.937 | **40.402** | **1.532×** `[1.525, 1.538]` |
| `unicode_and_special_tokens` | 4 | 34.979 | **20.815** | **1.680×** `[1.635, 1.707]` | 86.351 | **52.569** | **1.636×** `[1.630, 1.641]` |
| `json_number_rendering` | 5 | 43.445 | **26.193** | **1.657×** `[1.636, 1.684]` | 107.412 | **66.398** | **1.632×** `[1.625, 1.636]` |
| **四请求几何均值** | **21** | — | — | **1.6456×** | — | — | **1.6088×** |

撤销版在四个请求上的配对加速几何均值为 `1.0024×`（P6）与 `0.9997×`（E18），确认加速完全来自 Zev 的守卫精确倒数宽行 SIMD 内核。
