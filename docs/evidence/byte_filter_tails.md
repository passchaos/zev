# AVX2 字节筛选的标量余段

`filterInto` 的 AVX2 余段仍逐字节读取。每个真实字节复制到 8 个 lane，用同一逐元素谓词求值并消费 lane 0 的结果。Zig 0.16 的 LLVM 后端在这种掩码表示下把实测 x86-64-v3 尾循环的每字节布尔栈写从三次降为零。输出顺序、读写范围与容量不足时的消费位置由原接口契约约束。[前后机码](byte_filter_tails/isa.json)

以 `9ce8b64` 的 AVX2 实现为基线，沿用固定 Vort 数据和真实 Highway `cf2ce3b1` 的三种对照。i9-13900K 逻辑核 6 使用 Zig 0.16 LLVM ReleaseFast x86-64-v3。同一产物的六个入口在 5 个进程各交错 24 轮，17 个形状共 12,240 条样本，逐次检查输出前缀、消费位置和哨兵。[原样本](byte_filter_tails/samples.ndjson.gz) · [配对统计](byte_filter_tails/summary.json.gz)

| 输入 | 相对 `9ce8b64` | 各进程 95% 区间跨度 | 相对最快 Highway |
|---|---:|---:|---:|
| 7 字节 | 1.1205× | 1.1036–1.1685 | 0.7668× |
| 15 字节 | 1.1043× | 1.0735–1.1529 | 1.0860× |
| 17 字节 | 1.0892× | 1.0246–1.1707 | 0.9043× |
| 31 字节 | 1.1732× | 1.1318–1.1996 | 1.1684× |
| 33 字节 | 1.0905× | 1.0328–1.1457 | 0.8330× |
| 65 字节 | 1.0792× | 1.0259–1.1306 | 0.8530× |
| Vort v1，127 B 容量 | 1.0859× | 1.0407–1.1128 | 1.0952× |

16、32 字节整块相对旧 Zev 的配对中位数为 1.0002× 和 0.9974×，区间跨过持平。Vort v1、v2 相对最快 Highway 为 2.6152×、1.4735×。全空和全满对照仍由最快 Highway 领先。

新增保护页测试覆盖 0–65 字节、输入页起始与终止、每个输出容量，并使用要求所有输入非零的谓词检查填充域。x86-64-v3 LLVM Debug 和 ReleaseSafe 的六项内存测试各在真机、QEMU 通过。AArch64 QEMU 的两项筛选测试通过。

保留六批单进程试跑的样本及统计。拼接读取 2–7 字节、外提短尾以及空目标首命中快路，在试跑中使 16 或 32 字节完整块变慢。保持一 lane 结构的布尔标量重写和 `u1` 转换未获得短尾收益。[原型与负证据](archives.md) (`byte_filter_tails/pilots.tar.gz`)

后续复测加入 128 字节批处理和容量边界路径。 [批处理证据](byte_filter_batches.md)

## imx 消费兼容性

imx 在固定基线 `66d48cd8d` 上分别链接 Zev `9ce8b64` 和 `391a3da`。两版各通过 61 项，包括 15 个公共 PNG 解码用例、32 个短行 PNG、4 个历史调色板查表和 10 个实图 AVIF。每个 AVIF 的 owned 与 caller-buffer 输出逐字节一致。离线校验器复算了两版共 122 条签名。构建回执记录两个完整 stripped ELF 的 SHA-256 均为 `81231f6a7d796d85324586268848dde147a51aa27234acf65393a06217faacd7`。另在历史 imx 基线 `83cc6291f` 上核对了三个 Zev 修订，每版各 65 条 PNG 和 22 条 AVIF-YUV 转换签名。[imx 固定回执与离线复跑入口](https://github.com/passchaos/imx/tree/bc6879696a80427cac50b01b51521e4fbd8862c6/docs/evidence/zev-byte-filter-consumer-20261223)

对 imx 及七个固定依赖的生产源码重新检索后，Zev `filterInto` 和 `compressStore` 的调用数均为零。唯一同名的 WebP 私有函数在每个输入位置写入一个 alpha 预测残差。本次图像回放的计时样本数为零。容量不足时的停止位置、续跑行为和吞吐由上文的 Zev 专项测试与 Vort 语料对照覆盖。[固定源码扫描](https://github.com/passchaos/imx/blob/bc6879696a80427cac50b01b51521e4fbd8862c6/docs/evidence/zev-byte-filter-consumer-20261223/source-audit.json) · [WebP 实现](https://github.com/passchaos/imx/blob/66d48cd8d11313e9403faf542948fc804492ed5c/src/codecs/webp/alpha.zig#L467)

## 复跑 Zev 筛选对照

在 Zev `391a3da` 的工作树执行下列命令以复现本页对照。

```sh
python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --zev-before 9ce8b64 --cpu 6 --output /tmp/zev-filter-tails
```
