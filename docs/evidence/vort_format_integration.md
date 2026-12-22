# Vort 完整格式调用的 CRC 对照

在 Vort `e3146d052` 源码快照中，仅在 `crc32UpdateBest` 和 `Crc32C.update` 加入编译期开关。候选使用从 Git 归档获取的 Zev `609c6b8`，通过 URL 和 Zig 包哈希载入，原版 Zig 0.16.0 构建。三个 ReleaseFast 配置使用相同的 `baseline+aes+crc` 目标。候选通过生成的 `.direct` 调用 PMULL，保留 128 字节安全下限和原有短输入路径。撤销版只关闭开关，在同一份已接入的 Vort 源码上恢复原有 CRC 更新。没有改动 Vort 工作树。

## 内容和入口核对

原有 Vort `encodeGzipStoredAlloc` 生成三个文档的 stored-gzip wire 和 127、128、129 字节边界样本，Python gzip 和 CRC 独立核对 wire 与源文档。通过 `decodeGzipStored` 校验六份完整解码内容。各构建均拒绝只破坏尾部 CRC 的输入。ReleaseSafe 插桩构建实际观察到三个文档分别调用 1、4、30 次 PMULL，边界样本为 0、1、1 次。

VHDX 使用 Vort 仓库固定的 QEMU 9.2 dynamic 镜像。验证用生产 `parse` 打开镜像，逐项对照元数据，读取全盘 32 KiB 并检查 Vort 的固定参考 SHA-256。通过 `readRangeInto` 读取的 4 KiB 同全盘前缀逐字节比对。两份 header 的 CRC 均损坏、两份区域表的 CRC 均损坏，两种情况都拒绝打开。成功打开时实际命中 3 次 PMULL，另有 6 次 4 字节短更新沿用原路径。

撤销、插桩和 PMULL 构建的 `checksum.zig` 摘要相同。计时的 PMULL 产物通过最终 ISA 审计，其 SHA-256 与计时产物一致。原版和撤销版的 `.text` 均为 270,592 字节，PMULL 版增至 271,484 字节。[构建、校验与 ISA](vort_format_integration/summary.json)

## Apple M5 Pro 结果

计时包括格式解析、校验和解码写入，VHDX 另测打开后读取 4 KiB。输入已在内存，输出缓冲区已分配，每个进程预热后计时。三种后端的进程按轮轮转且正反相间，八个用例也按轮轮转。共 24 轮、576 份样本。表中耗时为中位数，比例为对原版的配对加速比。

| 生产入口和输入 | 原版 | Zev PMULL | 配对加速 |
|---|---:|---:|---:|
| stored-gzip，3,530 B | 333 ns | 123 ns | 2.72× |
| stored-gzip，223,082 B | 21.98 µs | 7.03 µs | 3.13× |
| stored-gzip，1,959,410 B | 196.87 µs | 63.98 µs | 3.07× |
| VHDX 打开 | 129.37 µs | 1.51 µs | 85.72× |
| VHDX 打开并读取 4 KiB | 129.21 µs | 1.58 µs | 81.97× |

127、128、129 字节 gzip 的配对加速比分别为 0.972×、1.004×、0.971×，这组短输入没有稳定收益。撤销版在全部八种输入上的加速比范围为 0.997–1.015×。此次测量覆盖指定的内存格式 API。还需验证实际文件 I/O、部署硬件和调用分布。现有默认 Plan 策略沿用冻结回放的准入结果。[原始样本](vort_format_integration/samples.ndjson.gz) · [冻结 CRC 准入](vort_crc_calibration.md)

```sh
python3 tools/benchmark_vort_integration.py --vort ../vort --zev-commit 609c6b8 \
  --zig zig --audit-python /path/to/audit-venv/bin/python --rounds 24 \
  --output /tmp/zev-vort-formats
```
