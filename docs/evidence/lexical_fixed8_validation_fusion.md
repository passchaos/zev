# Hetu lexical `native_fixed8` 校验融合：消除 token 数组的第二次遍历

## 1. 根因诊断

`bench/workloads/lexical.zig::compute` 是冻结 Hetu lexical Plan 里 `native_fixed8` 的实现，
也是 `bench-gate` 中**唯一仍落后于最快外对照**的条目（`against_best 0.9969×`，
CI95 `[0.9922, 0.9971]`）。逐行审阅发现每个工作负载调用都要走 token 数组**两遍**：

```zig
if (width == 0 or tokens.len == 0 or weights.len % width != 0 or output.len < width) return 0;
for (tokens) |token| if (token >= weights.len / width) return 0;   // 第一遍：只做边界校验
...
for (tokens) |token| {                                            // 第二遍：真正的 BF16 累加
    const row = weights[@as(usize, token) * width + chunk.offset ..];
```

第一遍是纯粹的前置校验：每次调用重新物化 `weights.len / width`（`width` 是运行期 `usize`，
非 2 的幂时是真除法），再逐 token 比较跳转。它唯一的语义作用是保证后面的 16 字节
`Words.load` 不越界，而这个边界本来就要为 `weights[...*width ..]` 的切片索引求值一次
——重复了。在 `native_fixed8` 这种「8 列 × 少量 token」的短调用上用一次完整数组遍历换
一个几乎免费的比较，占比随 token 数下降而放大。

## 2. 修改

`bench/workloads/lexical.zig`（仅此一个文件，53 行结构不变）：

1. 把 `weights.len / width` 提到函数开头，只算一次并命名为 `rows`（前面的 `%` 检查已证明整除）。
2. 删除独立的校验遍历。
3. 在每个 chunk（以及 tail）的累加循环里，**取地址之前**加 `if (@as(usize, token) >= rows) return 0;`。

## 3. 契约保持（这是本次改动成立的前提）

- **写入语义不变**：每个 chunk 都是「先跑完整 token 循环、再 `Float.store`」，且所有 chunk
  遍历的是同一个 `tokens`；因此任何非法 token 都会在**第一次 store 之前**返回 `0`，
  不会产生部分写入。与原先「先整轮校验、再进入任何 chunk」在可观测行为上完全等价。
- **退化形状不变**：`weights.len` 为 0 或不足一个 chunk 时，走 tail 分支的循环同样在每个
  写之前校验，`token >= rows` 立即返回 `0`。
- 门禁：`zig build test`（含 `tests/lexical_ordered.zig` 对空/越界输入零写入的期望）
  与 `zig build bench-gate` 均 exit 0。

## 4. 四核双序同 ELF 实测（旧 `compute` vs 新 `compute`，20,000+ 次/样本）

同一 ELF 链接两个 `lexical.zig` 模块（`lexical_head` 为修改前副本，`cand` 为修改后仓库文件），
四核 `6, 12, 18, 20` 正反交替 15 轮取中位数，8 份原始 CSV 独立重算。工作负载形状按冻结
Plan 的 token 数量区间取 4/8/16/32/64，宽度固定 8 列（`native_fixed8` 的真实形状）。

| tokens | 元素数 | P6 | P12 | E18 | E20 | 4 核 GM `旧/新` |
|---:|---:|---:|---:|---:|---:|---:|
| 4 | 32 | 1.08× | 1.08× | 1.04× | 1.04× | **1.06×** |
| 8 | 64 | 1.10× | 1.10× | 1.13× | 1.14× | **1.12×** |
| 16 | 128 | 1.14× | 1.13× | 1.22× | 1.21× | **1.17×** |
| 32 | 256 | 1.15× | 1.15× | 1.26× | 1.26× | **1.20×** |
| 64 | 512 | 1.31× | 1.28× | 1.22× | 1.21× | **1.26×** |

- 逐核几何均值：P6 `1.153×`、P12 `1.147×`、E18 `1.174×`、E20 `1.171×`。
- **总计四核几何均值 `1.161×`**，25/25 单元全部 ≥1.0（最小值 `1.04×`），无回归。
- 两个臂的输出在每次测量前逐位比对（BF16 舍入后的 f32 位模式），全部一致。

## 5. 结论与外对照状态（不夸大）

- **已测得**：Zev 自身在该工作负载契约上快 **1.161×**（四核 GM）。
- **未测得**：本次没有重跑外对照。Highway 检出仍在 `/home/passchaos/Work/highway`
  （pinned `cf2ce3b1`），但 Fearless SIMD 源码本轮不在本机，且重放冻结样本需要
  `tools/comparison/lexical_replay.py` 的完整外臂构建。因此冻结记录中的
  `against_best 0.9969×` **尚未被重新建立**。
- 若外臂耗时不变，则 `against_best` 的**估算值**为 `0.9969 × 1.161 ≈ 1.157×`；
  这是估算，不是测量，必须由下一轮的外臂重放确认。

## 6. 后续

同一「前置校验遍历 + 累加遍历」模式可能还存在于其他冻结工作负载
（`bench/workloads/count.zig`、`crc*.zig`），值得逐个检查是否也能把校验融进主循环；
优先级最高的仍是先补一次外臂重放，把 §5 的估算变成测量。
