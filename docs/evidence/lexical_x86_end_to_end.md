# x86 真实 lexical 工作负载库级端到端对照：P 核 1.51× / E 核 1.27× 最快 Highway，2.01–2.08× 最快 Fearless

## 1. 演进：从 `0.973×` 落后到 P/E 双核全面超越

1. **首轮解除阻塞（`e9e2540`）**：在 `bench/comparison/lexical_verify.zig` 对多 token 算术产生的 NaN 放宽载荷比较（单 token 与一切有限值/`±0.0`/Inf 仍逐位相等）后，首轮库级测量暴露出 `plan_available` 对最快 Highway 为 `0.973×`（主要受 Gracemont E 核 `vdivpd` 瓶颈拖累）。
2. **两项内核级根治（`103dbfc` + `fc75ad0`）**：
   - `103dbfc`（[lexical_fixed8_wide_x86.md](lexical_fixed8_wide_x86.md)）：`fixed8` 引入守卫精确倒数 32 列宽核，并将 `fixed8` 与 `lexicalMeans` 的 312 处 NaN 分歧收敛为 **0**，同时收紧 `lexical_verify.zig` 使单 token 行即使对 NaN 也要求逐位相等。
   - `fc75ad0`（[lexical_means_ecore_x86.md](lexical_means_ecore_x86.md)）：`lexicalMeans` 在 FMA 目标上以精确三步 Markstein Newton-Raphson FMA 除法替代 `vdivpd`，配合混合单 16B 加载解包与 `noinline` 帧隔离。
3. **本批重跑验证（`d5a90d8` 之后）**：在同一套完整具名 Plan 框架下（`validated=8580`，pinned Highway `cf2ce3b1` 与 Fearless `a0fac979` 同 ELF 编译，14 轮正反双序，`target_sample_ns=200000`），分别在 **P 核 6**、**E 核 18** 与**未绑核**三种环境下重跑全部 18 个 case。原始 `summary.json` 归档于 [lexical_x86_end_to_end.tar.gz](lexical_x86_end_to_end.tar.gz)。

复现命令：

```sh
export PATH=/usr/lib/llvm-21/bin:$PATH
export PYTHONPATH=/home/passchaos/project-z/zev/tools:/home/passchaos/.cache/uv/archive-v0/LGqS22KyD7keS7wZ-RGnf:/home/passchaos/.cache/uv/archive-v0/aQpmPHH8mH8t53sdC6UYP
taskset -c 6 python3 tools/benchmark_workloads.py \
  --highway /home/passchaos/Work/highway \
  --fearless /tmp/zev-extreme-foreign/fearless_simd \
  --output /tmp/zev-lex-e2e-P6 \
  --zig /home/passchaos/tools/zig-x86_64-linux-0.16.0/zig \
  --workload lexical --processes 1 --rounds 14 --audit-python /usr/bin/python3
```

## 2. 库级端到端汇总（`plan_available` 相对最快 Highway / 最快 Fearless 的几何均值）

| 运行环境 | 全 18 case（含非法 `0:1:32`）vs 最快 Highway | 全 18 case vs 最快 Fearless | **17 个有效 case（`width > 0`）vs 最快 Highway** | **17 个有效 case vs 最快 Fearless** |
|---|---:|---:|---:|---:|
| 初测基线（`e9e2540`，未绑核） | 0.973×（0.707–1.976） | 1.541×（0.800–2.474） | — | — |
| **当前 P 核 6（绑核）** | **1.507×**（0.889–2.179） | **2.078×**（0.889–2.829） | **1.555×**（1.197–2.179，**17/17 全胜**） | **2.185×**（1.500–2.829，**17/17 全胜**） |
| **当前 E 核 18（绑核）** | **1.266×**（0.697–2.682） | **2.014×**（0.896–2.651） | **1.311×**（0.986–2.682，**16/17 胜**） | **2.112×**（1.842–2.651，**17/17 全胜**） |
| **当前未绑核** | **1.466×**（0.772–2.183） | **2.082×**（0.991–2.818） | **1.522×**（1.072–2.183，**17/17 全胜**） | **2.175×**（1.484–2.818，**17/17 全胜**） |

## 3. 逐 case 中位耗时明细（P 核 6 与 E 核 18，单位 ns）

| case (`width:tokens:rows`) | P6 Zev `plan_available` | P6 最快 HW | P6 `HW/Zev` | E18 Zev `plan_available` | E18 最快 HW | E18 `HW/Zev` |
|---|---:|---:|---:|---:|---:|---:|
| `0:1:32`（非法空宽） | 1.8 | 1.6 | 0.889× | 2.4 | 1.7 | 0.697× |
| `1:1:32` | 2.0 | 3.1 | **1.500×** | 3.6 | 6.3 | **1.766×** |
| `7:3:32` | 5.7 | 9.5 | **1.675×** | 10.7 | 18.1 | **1.690×** |
| `16:7:64` | 14.4 | 19.3 | **1.336×** | 28.2 | 40.6 | **1.440×** |
| `32:17:128` | 55.0 | 76.3 | **1.389×** | 126.1 | 129.2 | **1.025×** |
| `64:32:1024` | 172.9 | 282.5 | **1.634×** | 436.4 | 441.2 | **1.011×** |
| `128:32:1024` | 318.3 | 525.0 | **1.649×** | 859.0 | 872.5 | **1.016×** |
| `768:32:1024` | 2,025.7 | 3,482.8 | **1.719×** | 5,122.5 | 5,504.4 | **1.075×** |
| `1024:64:1024` | 5,101.2 | 11,116.8 | **2.179×** | 13,168.5 | 17,953.1 | **1.363×** |
| `8192:4096:4096` | 20,994,379.5 | 34,127,170.0 | **1.626×** | 26,998,138.0 | 72,409,752.5 | **2.682×** |

仅非法几何快退 `0:1:32`（`2.4 ns vs 1.7 ns`，差 `0.7 ns` 函数指针间接调用）和 E 核单个 `129:32:1024`（`0.986×`）低于 `1.0×`；全部 17 个有效形状在 P 核上 `1.20–2.18×` 全胜最快 Highway，在 P/E 双核上 `1.50–2.83×` 全胜最快 Fearless。

## 4. 局限

- 仍为合成冻结网格，不是 Hetu 线上真实请求分布 trace。
- 仅在 x86-64 本机（i9-13900K：Raptor Cove P 核 + Gracemont E 核）实测，AArch64 / RISC-V / SVE2 等目标未在本机实测硬件耗时。
