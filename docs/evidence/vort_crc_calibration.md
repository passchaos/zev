# Vort 冻结 CRC 调用序列复验

以 Vort `e3146d052d12469dee4a54a6524ccc883a14225b` 为源。冻结工具直接调用 Vort 的格式 API，再根据 wire 中的边界和校验字段提取 CRC 更新。训练与留出按来源文件隔离。

- **IEEE CRC-32**。用 Vort 的 `encodeGzipStoredAlloc` 将六个已提交项目文档编码为独立 gzip 成员，再使用生产 `decodeGzipStored` 验证解码和 trailer。回放保留每个成员的复位、每个 stored block 的调用顺序、长度与 wire 偏移模 64。训练是三个成员、七次更新，留出是三个不同成员、35 次更新。[Vort stored 解码](https://github.com/passchaos/vort/blob/e3146d052d12469dee4a54a6524ccc883a14225b/src/deflate.zig#L18173)
- **CRC-32C**。训练使用 Vort 生成的 dynamic VHDX，留出使用仓库中 QEMU 9.2.4 生成的独立 VHDX。两份镜像均实际进入 Vort 的 `Archive.init`。回放两个有效头和第一个有效区域表，各执行首四字节、补四个零、剩余 4088 或 65528 字节，共每份九次更新。[Vort VHDX reader](https://github.com/passchaos/vort/blob/e3146d052d12469dee4a54a6524ccc883a14225b/src/vhdx/archive.zig#L20) · [VHDX 校验](https://github.com/passchaos/vort/blob/e3146d052d12469dee4a54a6524ccc883a14225b/src/vhdx/format.zig#L364)

语料保存真实 payload、分段对齐偏移、每次更新后的独立 CRC 值和格式最终 CRC。IEEE 使用 Python `zlib.crc32`，CRC-32C 使用位级参考。Vort 的源文档沿用与 Zev 相同的 MIT 许可。此次测量只计这些格式调用的 CRC 更新与分派，解包、拷贝、分配、文件 I/O 和完整应用耗时另行验证。[语料与摘要](vort_crc_corpus/)

## 方法

比较路径包括裸基线、预取自同一 Plan 的独立对象入口、`baseline` / `available` / `planned` 三种完整 Plan、允许内联的 native、真实 Highway 静态/动态/native，以及直接编译自 Vort 的 IEEE `crc32UpdateBest` 和 VHDX 实际调用的 `Crc32C.update`。native 与 Vort 每次只跨一次批量 ABI。在计时前对每条路径逐次核对中间值；计时内核对每个批次的终值和。记录首个与重复 resolve，及两个独立消费程序的 `.text` 和最终 ISA。

每种多项式分别在训练集比较 `null`、`0`、`128`、`8192`、`65528`。只有 `prefer_from` 可变，独立内核对象摘要必须相同。IEEE 折叠的 `requires_len=128` 始终有效。由训练选择候选和最快合法对照，各跑五个独立留出进程，并对 16 个预先指定的关键长度各执行三次。每进程 24 轮，使用轮转且正反相间的顺序；按较快路径估算批量长度。关键长度退化以至少两个进程的配对区间都显示超过 3% 为准。

## Apple M5 Pro 结果

下表每个时间是五个独立进程中位数的中位数，单位为 µs/完整序列。Zig 为原版 0.16.0，Highway 固定于 `63b07a61fa8db942df81ef573bff4400c5442986`。比较相同数据和更新顺序，每条路径可使用自己的算法。

| 多项式 | 基线 Plan | 候选 Plan | 训练选出的最快对照 | Highway native | Vort 原路径 |
|---|---:|---:|---:|---:|---:|
| IEEE CRC-32 | 3835.86 | 44.96 | 44.94（独立专用对象） | 168.52 | 192.63 |
| CRC-32C | 129.44 | 1.512 | 1.507（Zev native 内联） | 5.979 | 129.45 |

IEEE 留出命中 35 次 PMULL。候选为 `prefer_from=0`，同时遵守 128 字节安全下限。相对基线配对中位加速 **85.31×**，相对最快合法对照为 **1.0003×**，95% 区间 **0.9922–1.0057**。CRC-32C 的 `prefer_from=128` 命中 3 次 PMULL、6 次基线，避开 4 字节更新。相对基线配对中位加速 **85.59×**，相对最快合法对照为 **0.9951×**，95% 区间 **0.9923–0.9975**。两者的关键长度均没有达到重复退化判据，两项都未通过默认策略要求的最快合法对照下界。默认策略保持基线。

首个基线 resolve 的五进程中位数分别为 9.42 µs 和 8.33 µs，重复探测分别为 12.52 µs 和 15.35 µs，单独计量。两个选中构建的 Plan 均为 360 字节，auto 对 direct 的 `.text` 增量分别为 27,056 和 27,192 字节。完整构建命令、耗时、内核和产物摘要、对应执行与最终 ISA 报告都已归档。本轮分别在两份选中构建验证了 17,024 组长度、偏移、初值和增量差分。

首轮诊断以较慢的基线决定批次，最快路径样本过短；此原因和被替换的结果保留在 [pilot.json](vort_crc_calibration/pilot.json)。正式 IEEE 留出的单样本完整扫描 8–9 次。正式 116 份进程采样从原始 NDJSON、冻结输入和构建身份重新计算，收录于 `bench-gate`。[环境、构建与 ISA](vort_crc_calibration/environment.json) · [结果与配对区间](vort_crc_calibration/summary.json) · [原始样本](vort_crc_calibration/samples.tar.gz)

## 复现

完整格式入口的后续对照覆盖 Vort 的 stored-gzip 解码、VHDX 打开与读取，记录相同源码下的静态接入与撤销，见 [格式调用实测](vort_format_integration.md)。

```sh
python3 tools/freeze_vort_crc.py --vort /path/to/vort --output /tmp/zev-vort-frozen
python3 tools/calibrate_vort_crc.py --vort /path/to/vort --highway /path/to/highway \
  --audit-python /path/to/python-with-isa-decoder --build-dir /tmp/zev-vort-build \
  --output /tmp/zev-vort-samples
zig build test-vort-crc-evidence -j1
```
