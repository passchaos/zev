# Hetu lexical `native_fixed8` 校验融合：窄行有效、宽行反效果（负结果 + 真实外对照测量）

## 1. 出发点

`bench-gate` 把冻结 Hetu lexical 记为 `against_best 0.9969×`（CI95 `[0.9922, 0.9971]`），
是实现里唯一仍落后最快外对照的条目。审阅 `bench/workloads/lexical.zig::compute` 发现每次
调用把 `tokens` 走两遍：一遍只做 `token >= weights.len / width` 前置校验，一遍做 BF16 累加。

## 2. 尝试的改动（已回退）

把行数上限提到入口只算一次、删除独立校验遍历、把 `token >= rows` 移进累加循环的取址之前。
写入语义仍然成立：每个 chunk 先跑完 token 循环再 `Float.store`，且所有 chunk 共用同一
`tokens`，非法 token 一定在任何写入之前返回 `0`。

## 3. 测量一：窄行（width = 8）确实变快

同一 ELF 链接修改前/后的真实 `lexical.zig` 模块，四核 `6, 12, 18, 20` 正反交替 15 轮取中位数：

| tokens | 元素数 | P6 | P12 | E18 | E20 | 4 核 GM `旧/新` |
|---:|---:|---:|---:|---:|---:|---:|
| 4 | 32 | 1.08× | 1.08× | 1.04× | 1.04× | **1.06×** |
| 8 | 64 | 1.10× | 1.10× | 1.13× | 1.14× | **1.12×** |
| 16 | 128 | 1.14× | 1.13× | 1.22× | 1.21× | **1.17×** |
| 32 | 256 | 1.15× | 1.15× | 1.26× | 1.26× | **1.20×** |
| 64 | 512 | 1.31× | 1.28× | 1.22× | 1.21× | **1.26×** |

四核总计 `1.161×`，25/25 单元 ≥1.0。但 `width = 8` 时 `compute` **只有一个 chunk**。

## 4. 测量二：真实冻结形状（width = 4096）反而变慢

`freeze_hetu_lexical` 的 `WIDTH = 4096`，即 `native_fixed8` 的真实形状是 512 个 chunk。
把校验移进循环后，检查从 `O(tokens)` 变成 `O(512 × tokens)`——6 个 token 就是 3,072 次额外比较。

同一套四臂对照（Zev 旧 / Zev 新 / Highway `cf2ce3b1` Clang-21 六种模式 / Fearless `a0fac979` 三种模式），
四核 × 正反双序 × 8 轮中位数（原始样本见 `lexical_fixed8_validation_fusion.tar.gz`）：

| case（width:tokens:rows） | `旧/新` | 最快 Highway `/新` | 最快 Fearless `/新` | 胜出的 Highway 模式 |
|---|---:|---:|---:|---|
| 4096:6:128 | 0.989× | 0.983× | 1.030× | `highway_dynamic` |
| 4096:11:128 | **0.952×** | **0.823×** | 0.976× | `highway_native` |
| 4096:24:256 | 0.999× | **0.870×** | 0.985× | `highway_vector_g2` |

`旧/新` 全部 ≤ 1，即融合版在真实形状上**净回归 1.9%**（11 token 处 −4.8%）。**因此已回退**，
`bench/workloads/lexical.zig` 恢复为与 `1117f0f` 完全一致，改动没有留在代码里。

对照的 A/A 质量：同一 revision 的 `old_ordinary` vs `next_ordinary` 在三档 case 上为
`1.000 / 0.992–1.003 / 1.001`，测量噪声约 ±0.5%。

## 5. 由此得到的真实差距（这才是本轮的主要收获）

用回退后的实现（`旧` 列）除以最快 Highway，得到冻结形状上 Zev 与外对照的真实比值：

| case | Zev / 最快 Highway | Zev / 最快 Fearless |
|---|---:|---:|
| 4096:6:128 | 0.994×（持平） | 1.041× |
| 4096:11:128 | **0.864×（落后 13.6%）** | 0.912× |
| 4096:24:256 | **0.871×（落后 12.9%）** | 0.985× |

即：**在 `native_fixed8` 的真实 4096 列形状上，Zev 落后最快 Highway 13–14%（11/24 token），
落后最快 Fearless 2–9%，只在 6 token 处基本持平。** 这与冻结记录的 0.9969 并不矛盾——
冻结值是对整个 Plan 多形状取的中位数，而逐形状看，宽行多 token 才是真正的落后点。

## 6. 结论与后续

- **负结果（保留）**：把前置校验融进 chunked 累加循环，窄行（单 chunk）`1.161×`，
  但真实宽行形状 `0.952–0.999×`，已回退，不留代码。
- **新的明确目标**：4096 列 × 11/24 token 上相对 `highway_native` / `highway_vector_g2`
  的 13–14% 差距。这两个模式都赢在**把 4096 列的遍历做成更大的连续块**，
  而 Zev 的 `.fixed = 8` 路径每 8 列就重走一遍 token 循环（`O(512 × tokens)` 次
  16 字节加载 + `vpmovzxwd` + `vcvtps2pd`），缓存局部性远差于按行连续累加。
  下一步应当把 `fixed8` 改成**外层按 8 列分块、内层按 token 顺序累加**之外的
  「一次展开多列、token 内层」结构，或直接把 8 列扩成 32/64 列的向量宽度以摊薄
  每 token 的循环开销——这需要新的四臂测量确认，不能只靠结构直觉。

## 7. 补充：窄行（width = 8）的四臂真实外对照

同一套四臂对照（`run1`，`cases = 8:3:32, 8:8:64, 8:32:256`，四核 × 正反双序 × 10 轮）在窄行上给出：

| case（width:tokens:rows） | `旧/新` | 最快 Highway `/新` | 最快 Fearless `/新` |
|---|---:|---:|---:|
| 8:3:32 | 1.137× | 1.045× | 1.200× |
| 8:8:64 | 1.157× | 0.962× | 1.346× |
| 8:32:256 | 1.259× | 0.989× | 1.095× |

三档 case 几何均值：`旧/新 1.183×`、`最快Highway/新 0.998×`、`最快Fearless/新 1.209×`。

含义要读准：融合版在窄行只是**追平**最快 Highway（`0.998×`，即还慢 0.2%）；换算回当前实现，
**当前 `fixed8` 在窄行上落后最快 Highway 约 18%（`1.183 × 0.998 ≈ 1.18`）**，
与 §5 在 4096 列测到的 13–14% 属同一量级。也就是说这不是某个形状的偶发问题，
而是这个内核相对 Highway 的**整体 ~15–18% 差距**，融合只治了窄行的症状并加重了宽行。
对 Fearless 则在两个形状上都已领先（窄行 `1.209×`，宽行 `0.985–1.041×`）。

## 8. 复现命令（pinned 外对照）

```sh
# 1) 构建外对照（Highway cf2ce3b1 / Fearless a0fac979）
PATH=/usr/lib/llvm-21/bin:$PATH python3 bench/comparison/lexical_optimized/build_foreign.py \
  --highway /home/passchaos/Work/highway \
  --fearless /tmp/zev-extreme-foreign/fearless_simd \
  --output /tmp/zev-extreme-foreign/build \
  --clang clang++ --cargo /home/passchaos/.cargo/bin/cargo

# 2) 四臂测量（--candidate-revision 默认 WORKTREE，--baseline 取被比较的 revision）
PATH=/usr/lib/llvm-21/bin:$PATH python3 bench/comparison/lexical_optimized/run.py \
  --foreign /tmp/zev-extreme-foreign/build --output <新目录> \
  --zig /home/passchaos/tools/zig-x86_64-linux-0.16.0/zig \
  --baseline 1117f0f --cpus 6,12,18,20 --processes 2 --rounds 8 --duration-ns 500000 \
  --cases 4096:11:128,4096:24:256,4096:6:128 --offsets 0
```

注意：`run.py` 打到 stdout 的每行比值是**逐轮/逐文件**的，会明显偏乐观；必须读
`summary.json` 的 `results[].timings_ns` 自己按 case 取几何均值（§4、§7 的表都是这样算的）。
