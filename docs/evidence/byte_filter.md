# NEON 精确字节压缩

`Block(u8, .{ .fixed = 16 }).compressStoreNeon` 及对应的 `i8` 入口稳定压缩命中 lane，目标切片只需容纳 `mask.count()` 个元素。小端 AArch64 LLVM 目标须具备 NEON。全选整块写入，全空不访问目标。混合 mask 用三个 ADDP 归并掩码、两份半块索引经一次 TBL 提取值，再精确写入每半块的命中前缀。半块的首尾字或半字可相交，写入范围始终限于命中前缀。索引表和计数表共 2,304 字节。

Apple M5 Pro 本机在 Debug、ReleaseSafe、ReleaseFast 均实际运行保护页测试。每档分别以 `u8` 与 `i8` 遍历全部 65,536 个掩码。目标紧邻禁止访问页，前置哨兵、输出值的顺序、空目标和命中数量均核对。通用 `filterInto` 的容量分界和续跑测试通过。错误元素类别、x86、无 NEON 和大端目标的显式编译拒绝通过。Linux ELF 已交叉编译，实际保护页执行由 QEMU CI 验证。

## 配对对照

Vort `e3146d052` 的 LZFSE 参考数据在十六进制解码前去除 ASCII 空白。用两份固定长度的原始文件比较这段筛选工作，另取 16/32 字节两侧的前缀、重复工作集、精确和受限目标容量及不同命中密度。四条路径使用相同 C ABI，均核对输出字节、消费边界和哨兵。Zev 专用循环对完整块使用 `compressStoreNeon`，尾部及容量不足时继续按原顺序筛选。Highway 对照在目标容量够一整块时使用 `CompressBlendedStore`，精确短容量通过本地向量暂存后拷贝，以满足相同切片边界。[Vort LZFSE 参考路径](https://github.com/passchaos/vort/blob/e3146d052d12469dee4a54a6524ccc883a14225b/src/lzfse/container.zig#L324) · [Highway 的写入契约](https://github.com/google/highway/blob/63b07a61fa8db942df81ef573bff4400c5442986/g3doc/quick_reference.md#compress)

| 输入 | 通用 Zev | 显式 NEON 循环 | Highway |
|---|---:|---:|---:|
| LZFSE v1，1,701 B | 495.13 ns | 65.46 ns | 61.37 ns |
| LZFSE v2，409 B | 121.27 ns | 16.29 ns | 17.71 ns |
| v1，目标仅 127 B | 42.88 ns | 9.94 ns | 10.21 ns |
| 随机半数命中，16 KiB | 7.564 µs | 2.255 µs | 3.221 µs |
| 全空，16 KiB | 2.997 µs | 0.857 µs | 0.496 µs |
| v1 重放，13.9 MB | 4.139 ms | 0.640 ms | 0.525 ms |

5 个进程各 16 轮交错，17 个形状共 5,440 条计时，表中为各进程中位数的中位数。实测产物的四个入口通过基线 NEON 指令复审，显式循环内联了 SHRN、ADDP 和 TBL。含测量程序的 `.text` 为 250,648 字节。[逐形状摘要](byte_filter/report.json) · [样本](byte_filter/samples.ndjson.gz) · [配对区间](byte_filter/summary.json.gz) · [实测指令](byte_filter/isa.json)

自动替换候选的 15 字节短输入在三个进程重复退化超过 3%，因此 `filterInto` 与通用 `compressStore` 保持原实现。Vort 的文件解码和 Highway 的其他实现没有纳入这组计时。[自动候选短测样本](byte_filter/automatic_prefix_15.ndjson.gz)

```sh
python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway --zig zig --output /tmp/zev-filter
```
