# 冻结 Clef-Flash 词向量调用复验

请求来自 Hetu `949cc32baf7768f35dd3843fbb4dca068ddcf122` 中官方 tokenizer 生成的 `prepare_oracle.json`。训练使用 `choice_noul_score` 和 `fallback_and_overrides`，留出使用 `unicode_and_special_tokens` 和 `json_number_rendering`。两组保留请求内的选项和 token 顺序，分别有 12 和 9 个选项。Vocab 为 248,320，词向量为 4,096 列，选项 token 数在 6–24 之间。[官方准备记录](https://github.com/passchaos/hetu/blob/949cc32baf7768f35dd3843fbb4dca068ddcf122/src/runtime/decision/clef/testdata/prepare_oracle.json)

权重切片来自 Cloudflare 发布的 `Cloudflare/clef-flash`，版本 `fb4417d31c1d0f9e7e77f1141b40aaede7491e00`，`model-00001-of-00004.safetensors` 的 `lm_head.weight`。只读取请求所用的 82 个去重 BF16 行。下载验证 `206`、准确区间和完整 shard 的声明长度，冻结报告保存登记的 LFS 摘要、实际读取的 safetensors 头和每行摘要。`.bin.gz` 是该模型的部分权重及基准预期值，按原模型的 Apache-2.0 许可分发。[原模型](https://huggingface.co/Cloudflare/clef-flash/tree/fb4417d31c1d0f9e7e77f1141b40aaede7491e00) · [模型许可](hetu_lexical_corpus/MODEL-LICENSE.txt) · [语料](hetu_lexical_corpus/)

回放将选中行写到稀疏分配的虚拟 checkpoint。保留原 vocab、每行 8192 字节、tensor 起点在文件的 4680 字节位置以及原 token ID。完整 embedding 的约 1.9 GiB 仅保留虚拟地址，实际写入的两份冻结语料分别有 51 和 47 行。离线独立标量参考按 token 顺序在 f64 累加，经 f32 转换并做 BF16 最近偶数舍入。编译真实 Hetu `lexical.means` 读取同一视图，核对全部 86,016 个输出元素和输出哨兵。[Hetu 实现](https://github.com/passchaos/hetu/blob/949cc32baf7768f35dd3843fbb4dca068ddcf122/src/runtime/decision/clef/lexical.zig)

## 方法

只在回放构建中把额外档位改为 Zev 的固定 8 列实现，并以 token 切片长度做性能分界。macOS 的独立对象按现有 `arm_i8mm` 档位编译，原生探测授权其完整编译目标。归档反映实测的编译档位与选中入口，算法本身是有序 f64 累加。比较同一基线/特化对象直调、完整 Plan、普通和固定 8 列内联、真实 Highway 静态/动态/native 和 Fearless 静态/动态。所有路径每次计时后逐位验证全部输出。

四种 `prefer_from` 仅在训练集选择，由训练挑出最快合法对照，再用五个独立进程重放留出。每进程 30 轮，轮转且正反相间。增加 12 个预先指定的关键形状，每形状三次，覆盖两个候选分界两侧、非整向量宽度以及 64 MiB 合成大表。完整 replay 单独记录 resolve、各档实际入口数、产物体积和独立消费程序 ISA。当前样本衡量词向量阶段；tokenizer、模型加载、整个 Clef 请求延迟及其他硬件吞吐需要验证。

## Apple M5 Pro 结果

| 路径 | 留出序列时间（µs，五进程中位数的中位数） |
|---|---:|
| Zev baseline Plan | 606.493 |
| Zev 固定 8 列 planned Plan | 44.995 |
| 同一专用对象直调 | 44.947 |
| Zev 固定 8 列 native 内联 | 44.745 |
| Highway native | 606.771 |
| Fearless dynamic | 114.942 |

训练选择 `prefer_from=0` 与固定 8 列 native 内联作为最快合法对照。9 个留出选项均绑定到固定 8 列的专用对象。相对 baseline Plan 的配对中位加速为 **13.486×**，95% 区间 **13.439–13.566**。相对最快合法对照为 **0.9969×**，95% 区间 **0.9922–0.9971**。关键形状没有重复出现超过 3% 的基线退化。专用 Plan 在这台机器上没有达到相对最快合法对照的准入要求，默认策略保留基线。

独立 runtime 消费程序比 direct 多 4,216 字节 `.text`，其 Plan 为 216 字节。首个和重复 resolve 分别约 7.33 µs 和 12.19 µs，单独计量。选中阈值的合计构建命令耗时约 16.27 秒，使用隔离 Zig 本地缓存，复用已存在的工具链缓存。四个阈值的内核对象摘要一致。[构建、Hetu 交叉验证与 ISA](hetu_lexical_calibration/environment.json)

正式归档包含 45 份进程样本。独立验证器重新读取 BF16 行、token 跨度、黄金输出、原始样本与 ISA 报告，复算选档、训练参考、留出置信区间和最终决定。该验证已纳入 `bench-gate`。[结果](hetu_lexical_calibration/summary.json) · [原始样本](hetu_lexical_calibration/samples.tar.gz)

在完整准备请求上，Hetu 的生产 `lexical.means` 另验证了固定八列 `.direct` 接入与撤销。四个请求相对原有八列 SIMD 循环获得 1.044–1.057× 的配对加速。[完整请求的 CPU lexical 阶段](hetu_lexical_integration.md)

## 复现

```sh
python3 tools/freeze_hetu_lexical.py --hetu /path/to/hetu --output /tmp/zev-hetu-frozen
python3 tools/calibrate_hetu_lexical.py --hetu /path/to/hetu --highway /path/to/highway \
  --fearless /path/to/fearless --audit-python /path/to/python-with-isa-decoder \
  --build-dir /tmp/zev-hetu-build --output /tmp/zev-hetu-samples
zig build test-hetu-lexical-evidence -j1
```
