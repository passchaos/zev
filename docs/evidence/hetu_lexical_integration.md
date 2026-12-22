# Hetu 完整准备请求的 CPU 词向量均值

实验通过 Hetu 的生产入口 `lexical.means` 处理四个已准备请求。使用 Hetu `949cc32b` 的源码快照和官方 `prepare_oracle.json`，完整保留请求的输入 token 及各选项的原始跨度。冻结 Clef-Flash 权重按原 token ID 写入稀疏 checkpoint，保留 248,320 行、每行 4,096 列和 4,680 字节的张量起点。[权重与独立参考](hetu_lexical_calibration.md) · [生产入口](https://github.com/passchaos/hetu/blob/949cc32baf7768f35dd3843fbb4dca068ddcf122/src/runtime/decision/clef/lexical.zig)

## 接入与验证

候选在原有张量、跨度和 token 校验后调用 Zev 的固定八列内核，通过 Git 归档 URL 和 Zig 包哈希载入 `0105239`。该路径使用生成的 `.direct`，每列保持原有 f64 累加顺序与 BF16 舍入。张量未按 u16 对齐时使用原有逐字节读取路径。原版已有八列 SIMD 循环。撤销版使用候选的同一份 Hetu 源码，通过编译期开关恢复原有路径。Hetu 工作树未改动。

四种构建均通过 Hetu 原有 lexical 测试和未对齐张量回退测试。ReleaseSafe 插桩版在一次请求校验中，每个选项恰好命中一次固定八列内核。正式计时的三个 ReleaseFast 二进制使用同一 macOS AArch64 baseline 目标。每份计时样本前后逐位核对请求的全部输出并检查写入边界，四个请求共 21 个选项和 86,016 个 f32 元素。候选的最终 ISA 审计覆盖 448 个基线函数与 83,811 条指令，审计与计时产物的 SHA-256 一致。原版和撤销版的 `.text` 均为 332,136 字节，候选为 332,892 字节。[构建、入口验证与 ISA](hetu_lexical_integration/summary.json)

## Apple M5 Pro 结果

每次调用包括查找张量、验证输入并完成该请求的全部选项。三条路径跨进程按轮轮转并交替正反顺序。24 轮共 288 份样本，每份计量 128 次对同一个请求的调用。时间为中位数，比例为各轮原版时间除以候选时间的配对中位数，区间来自 2,000 次配对 bootstrap。

| 请求 | 选项数 | 原版 | Zev direct | 撤销 | 配对加速及 95% 区间 |
|---|---:|---:|---:|---:|---:|
| `choice_noul_score` | 8 | 41.547 µs | 39.614 µs | 41.644 µs | 1.049×（1.046–1.054） |
| `fallback_and_overrides` | 4 | 15.382 µs | 14.762 µs | 15.347 µs | 1.044×（1.039–1.047） |
| `unicode_and_special_tokens` | 4 | 20.323 µs | 19.388 µs | 20.324 µs | 1.047×（1.045–1.055） |
| `json_number_rendering` | 5 | 26.969 µs | 25.460 µs | 26.867 µs | 1.057×（1.054–1.061） |

撤销版四个请求的配对区间均包含 1。计时使用预先准备的请求、已映射的权重和已分配的输出缓冲区。整个 `Engine.decide`、tokenizer、权重加载、CUDA 和其他硬件留待实际部署验证。运行时默认选档沿用冻结 Plan 复验的结果。[原始样本](hetu_lexical_integration/samples.ndjson.gz) · [冻结 Plan 复验](hetu_lexical_calibration.md)

```sh
python3 tools/benchmark_hetu_integration.py --hetu ../hetu --zev-commit 0105239 \
  --zig zig --audit-python /path/to/audit-venv/bin/python --rounds 24 \
  --output /tmp/zev-hetu-request
```
