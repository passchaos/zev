# AVX2 精确字节压缩与可续跑筛选

`Block.compressStore` 对 LLVM x86-64 AVX2+POPCNT 的 8、16、32 个 `u8`/`i8` lane 使用按掩码稳定压缩。全空返回零，全满写完整块，混合块将各 8 字节组用一次 `VPSHUFB` 并行排列。若最终前缀仍容纳 8 字节，一次写满该位置，后续组再覆盖同一前缀内的未用字节。最靠后的组只写准确长度。每次写入都在最终返回的有效前缀之内。

字节 `filterInto` 使用编译目标的完整块与 16、8 字节尾块。块内命中数超过剩余容量时，先缩小块宽尝试，继续使用原顺序和同一回调。在单 lane 找到第一个放不下的命中时返回该输入位置，便于从 `src[consumed..]` 续跑。AVX2 与 NEON 复用同一个 8 字节排列索引表和短前缀写入逻辑。

对照使用 Vort `e3146d052` 的真实 LZFSE 十六进制文件。筛选条件为去掉 ASCII 空白，语义与 Vort 读取这些参考文件一致。六个模式使用相同的 C ABI、输出容量和输入，逐样本核对消费位置、完整有效前缀、未使用字节及首尾哨兵。Highway `cf2ce3b1` 比较 16、32 lane `CompressBlendedStore` 以及 32 lane `CompressStore` 配合本地缓冲和精确拷贝。旧 Zev 使用 `f19b387`。语料含原始文件、重放、短尾、恰好和受限容量及全空、全满、约半数命中的负载。

实测为 i9-13900K 逻辑核 6，Zig 0.16 LLVM ReleaseFast 与 GCC 13.3，针对 x86-64-v3。5 个进程各交错 24 轮，17 个形状共 12,240 条样本。计时边界为 ASCII 空白筛选。表内时间为各进程中位数的中位数，配对比用同一轮的原始样本计算。[样本](byte_filter_x86/samples.ndjson.gz) · [统计](byte_filter_x86/summary.json.gz) · [六个出口的实际编码](byte_filter_x86/isa.json)

| 输入 | 旧 Zev | AVX2 Zev | 本次最快 Highway | 配对加速 |
|---|---:|---:|---:|---:|
| Vort v1，1,701 B | 844.98 ns | 58.43 ns | 133.39 ns | 2.2704× |
| Vort v2，409 B | 205.08 ns | 13.51 ns | 19.67 ns | 1.4620× |
| v1，目标仅 127 B | 68.53 ns | 13.35 ns | 13.52 ns | 1.0134× |
| v1 重放，13.9 MB | 7.087 ms | 0.888 ms | 1.477 ms | 1.6481× |
| 约半数命中，16 KiB | 8.351 µs | 1.927 µs | 8.705 µs | 4.5131× |

Vort v1、v2 相对最快 Highway 的各进程 95% 区间分别落在 2.2427–2.5705×、1.4054–1.4774×。短容量的区间跨过持平。7、15、17、33、65 字节前缀及全满、全空输入仍由某条 Highway 变体领先。相对旧 Zev，全部 17 个形状的配对区间均高于持平。

x86-64-v3 的 ReleaseSafe 和 Debug 在真机、QEMU 上均通过 5 项保护页测试。`u8` 与 `i8` 分别覆盖全部 8、16 lane 掩码和 65,537 个 32 lane 掩码，检查稳定顺序、恰好容量与不写相邻内存。另对一段跨多个完整块的输入遍历每个输出容量并续跑。AArch64 QEMU ReleaseSafe 通过 3 项并按目标跳过两项 x86 专项。最终实测适配器通过指令许可审计，AVX2 路径包含三个宽度的 `VPMOVMSKB` 与 `VPSHUFB`。

后续版本对余段复用 8-lane 谓词降低，15 和 31 字节输入达到同口径最快 Highway 的 1.0860× 和 1.1684×。[余段复验](byte_filter_tails.md)

在 `9ce8b64` 工作树运行本页对照。

```sh
python3 tools/benchmark_byte_filter.py --vort ../vort --highway /path/to/highway \
  --cpu 6 --output /tmp/zev-filter-avx2
```
