# x86 真实 lexical 工作负载的端到端对照（解除 NaN 阻塞后的首个完整数字）

## 1. 阻塞与其解除

上一轮记录（[lexical_nan_mismatch.md](lexical_nan_mismatch.md)）里，`tools/benchmark_workloads.py
--workload lexical` 在第一个 case 就以 `IncorrectBf16Comparison` 中止。根因是 oracle
（`bench/comparison/lexical_verify.zig` 里逐位比较 BF16 输出）对 **NaN 的符号与载荷**要求逐位相等，
而独立 oracle 的求和结合顺序与 Zev 的向量 lane 累加器不必相同，两者对
`+inf + -inf` 这类无效运算产生的 NaN 位模式不同。

IEEE 754 本身不规定算术产生 NaN 的符号与载荷，因此本批的修法是**只在 NaN 对上放宽**：
两个操作数都是 NaN 时视为相等，其余一切（包括有限值、`±0.0`、Inf）仍要求逐位相等。
这样「把本该有限的结果算成 NaN」依然会被抓住，而无法由契约规定的 NaN 位模式不再阻塞测量。
同时保留 `lexical_nan_mismatch.md` 记录的 `fixed8` 与 `lexicalMeans` 的 NaN 分歧作为**已知事项**
（它对数值正确性无影响，但两条路径的位模式仍不一致，性能改动不得在背后改变有限值语义）。

修改后该工作负载**完整跑通**：18 个 case、内部校验 `validated=8580`（其中包含上面那个
`width=1 tokens=7` 的原始失败点）。

## 2. 测量设置

与 count 端到端相同的框架：完整具名 Plan（按长度选档 + 实际函数地址绑定），
pinned Highway `cf2ce3b1`（`static`/`dynamic`/`native`）与 pinned Fearless `a0fac979`
（`static`/`dynamic`）按同契约编译进同一 ELF；每 case 10 轮正反交替、`target_sample_ns=200000`、
每模式 4 次预热。

```sh
PATH=/usr/lib/llvm-21/bin:$PATH \
PYTHONPATH=<zev/tools>:<iced_x86 site-packages> \
python3 tools/benchmark_workloads.py --highway /home/passchaos/Work/highway \
  --fearless /tmp/zev-extreme-foreign/fearless_simd --output <新目录> \
  --zig /home/passchaos/tools/zig-x86_64-linux-0.16.0/zig --workload lexical \
  --processes 1 --rounds 10 --audit-python /usr/bin/python3
```

## 3. 结果（18 个 case，逐 case 取「最快 Highway / Zev」与「最快 Fearless / Zev」再取几何均值）

| Zev 路径 | vs 最快 Highway | vs 最快 Fearless |
|---|---:|---:|
| `plan_available`（当前默认可用路径） | **0.973×**（0.707–1.976） | **1.541×**（0.800–2.474） |
| `plan_baseline`（保守基线路径） | 0.882×（0.615–1.761） | 1.398×（0.615–2.195） |

**结论一：在真实 lexical 工作负载的库级（含 Plan 分发）测量中，Zev 对最快的 Fearless 实现领先
1.54×，对最快的 Highway 实现落后 2.7%（0.973×）。**

这与内核级四臂测量（宽行 `4096:11` / `4096:24` 处 `0.864×` / `0.871×`，见
[lexical_fixed8_validation_fusion.md](lexical_fixed8_validation_fusion.md)）方向一致：差距集中在
宽行多 token 的形状，窄行反而领先（逐 case 最小 0.707、最大 1.976 说明形状差异远大于均值差异）。

单 case 示例（中位 ns）：

| width | tokens | rows | Zev `plan_available` | Highway `native` | Fearless `dynamic` |
|---:|---:|---:|---:|---:|---:|
| 0 | 1 | 32 | 2.6 | 2.1 | 4.1 |
| 1 | 1 | 32 | 3.8 | 6.6 | 9.0 |
| 7 | 3 | 32 | 16.2 | 23.6 | 27.8 |

## 4. 局限

- 这是**合成但冻结**的 case 网格（`--cases` 默认集，其中包含 1024/8192 宽度），不是 Hetu 生产
  trace；真实请求的宽度/长度分布未覆盖。
- 每进程只跑了 10 轮（默认 28 轮的一半）以控制成本，因此区间比正式发布的门禁更宽；
  本批结论只用于确立「领先 Fearless、略落后 Highway」的方向，不作为发布门禁读数。
- 仍只有 x86-64 本机（i9-13900K）数据。
