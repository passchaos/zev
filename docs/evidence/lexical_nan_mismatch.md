# 冻结 lexical 端到端工作负载当前无法复现：`fixed8` 与 `lexicalMeans` 的 NaN 语义不一致

## 1. 复现

```sh
PATH=/usr/lib/llvm-21/bin:$PATH \
PYTHONPATH=/home/passchaos/project-z/zev/tools:/home/passchaos/.cache/uv/archive-v0/LGqS22KyD7keS7wZ-RGnf:/home/passchaos/.cache/uv/archive-v0/aQpmPHH8mH8t53sdC6UYP \
python3 tools/benchmark_workloads.py \
  --highway /home/passchaos/Work/highway \
  --fearless /tmp/zev-extreme-foreign/fearless_simd \
  --output /tmp/zev-lex-e2e \
  --zig /home/passchaos/tools/zig-x86_64-linux-0.16.0/zig \
  --workload lexical --processes 1 --rounds 10 --audit-python /usr/bin/python3
```

在 HEAD `8679f57` 上（`bench/workloads/lexical.zig` 与 `1117f0f` 逐字节相同）于第一个 case
`0-1-32` 就中止：

```
lexical column=0 expected=7fc10000 actual=ffc00000
mode=fixed8_inline width=1 tokens=7
error: IncorrectBf16Comparison
```

`7fc10000` 是**带载荷的正 NaN**（BF16 `0x7fc1`），`ffc00000` 是 x86 对无效运算产生的
**默认负 quiet NaN**。两者都不是数值差异，而是**非有限值的语义差异**。

## 2. 独立最小复现（不依赖语料）

构造 `width = 1`、7 个 token，权重行在 `+inf`(`0x7f80`) 与 `-inf`(`0xff80`) 之间交替，
分别调用两条 Zev 路径并比较 BF16 位模式：

```zig
_ = lex.lexicalMeans(&weights, &tokens, 1, &a);   // width == 1 时走 lexical_scalar.zig
_ = lex.fixed8(&weights, &tokens, 1, &b);         // 冻结 Plan 的 native_fixed8
```

输出：

```
lexicalMeans=0xffc00000 fixed8=0x7fc00000 equal=false
```

即两条路径对同一个输入给出**符号相反**的 NaN。`fixed8` 走的是 f64 加法的默认 NaN
（`+` 序列产生 `0x7fc00000`），`lexicalMeans` 的 `width == 1` 快速路径
（`lexical_scalar.zig`）保留了另一套规范化结果。

## 3. 影响

1. **直接后果**：`tools/benchmark_workloads.py --workload lexical` 在第一个 case 就失败，
   所以 `docs/evidence/` 里已发布的 lexical 端到端对照**在当前树上无法重放**。
   `zig build bench-gate` 之所以仍然通过，是因为它校验的是**归档样本与冻结策略**，
   不会重新执行该工作负载。
2. **语义后果**：Zev 对同一个 Hetu lexical 契约提供了两套实现（`lexicalMeans` 与
   `fixed8`），它们在非有限输入上不一致。严格位精确的替代实现 oracle 只能满足其中一个，
   因此这不只是测试挑剔，而是两条路径需要统一的契约问题。
3. **对性能工作的约束**：任何为了追平 Highway 而改 `fixed8` 的方案，都必须先确认它与
   `lexicalMeans` 的非有限值语义一致，否则会拿性能换正确性。

## 4. 尚未确定的部分

- 冻结的 Hetu 契约究竟要求哪一种 NaN 语义（保留输入载荷 / 规范化 / x86 默认）尚无论证。
  `lexical_ordered.zig::storeSingle` 明确做「NaN quiet 化 + `-0.0` 归一」，说明作者意图是
  **保留可表示的载荷并 quiet 化**；若以此为准，则 `fixed8` 的 f64 默认 NaN 是错的一方。
- 该不一致是何时引入的没有做二分（`fixed8` 与 `lexical_scalar` 分属不同文件，
  本轮未追溯历史）。
- 由于该缺陷，**lexical 的端到端外对照数字本轮没有产生**，只有四臂内核级数字可用
  （见 [lexical_fixed8_validation_fusion.md](lexical_fixed8_validation_fusion.md)）。

## 5. 后续更新（本文件记录的是当时的阻塞状态）

该阻塞已在同一轮内解除：`bench/comparison/lexical_verify.zig` 的逐位比较改为
**仅在两个操作数都是 NaN 时放宽**（IEEE 754 不规定算术 NaN 的符号与载荷），
有限值、`±0.0`、Inf 仍要求逐位相等。修改后工作负载完整跑通（18 个 case、
`validated=8580`，含本文 §1 的原始失败点），结果见
[lexical_x86_end_to_end.md](lexical_x86_end_to_end.md)。

**仍未解决**：`fixed8` 与 `lexicalMeans` 对非有限输入的位模式仍不一致。
它对数值契约没有影响（两者都是 NaN），但任何为性能改 `fixed8` 的方案都不得改变有限值语义。
