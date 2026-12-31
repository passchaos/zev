# AVX2 字节谓词计数

在 LLVM x86-64 AVX2 + POPCNT、原生向量宽度为 32 字节的目标上，`countIf(u8/i8)` 对小于 1024 字节的输入复用完整块计数循环。单个尾字节直接求值。其余尾部使用完全位于输入内的向量读取，重叠元素只计一次。16–31 字节的输入单独加载两个 XMM，最短一侧恰为 16 字节时只需一次加载。

长输入先计数对齐前缀，然后用四组独立的字节累加器处理 128 字节批次，累计未命中的数量。每个字节 lane 最多累加 255 次，随后 `VPSADBW` 将计数扩宽为 64 位。用批字节数减去未命中数得到命中数。末组保留 1–128 个字节，最后一个完整向量只计其中尚未统计的后缀。

## 原语对照

冻结行银行的输入按文件中的真实行长执行。训练文档共 514 行、43,434 字节；独立文档共 149 行、11,483 字节。每个实现共用 C ABI 与行调用边界。每次计时前逐行核对标量预期，每个样本核对累计计数。单行控制覆盖空输入、短尾、1024 字节切换点、两种实现的计数器扩宽边界和 1 MiB 工作集。指标为旧版或对照耗时除以候选耗时。

i9-13900K、Zig 0.16.0 LLVM ReleaseFast x86-64-v3。每个 ELF 含两次指向同一 `f853a7d` 函数的 A/A 标签、候选和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` 的两个静态 AVX2 入口。Highway 使用有符号字节阈值识别 UTF-8 续字节，一路按掩码 `CountTrue`，另一路先对齐长输入，使用四组字节累加器和 `SumsOf8`。每个条件按进程耗时中位数的中位数固定最快 Highway 入口，再计算逐轮配对比。Zev 的同一泛型谓词可用于任意字节数据，计数操作本身无需验证 UTF-8。

| 自然布局，两核范围 | 相对旧 Zev | 相对同 ELF 最快 Highway |
|---|---:|---:|
| 514 行文档 | 1.595–2.056× | 1.299–1.464× |
| 149 行文档 | 1.511–1.959× | 1.274–1.406× |
| 8 KiB 和 32 KiB 长度各自及前后一字节 | 1.498–1.845× | 0.998–1.429× |
| 1 MiB 及前后一字节 | 1.317–1.408× | 1.004–1.178× |

自然布局矩阵包含 45 个条件。GCC 13.3 和 Clang 21 各生成一个 ELF，每个 ELF 在 CPU 6 跑 5 个进程、CPU 8 跑 3 个进程，各 20 轮。CPU 6 的 14 个条件另将首行起始地址固定在模 64 的偏移 0、1、31，保留整份文档中其余行的相对布局。每个偏移跑 3 个进程各 20 轮。六组显式偏移复验中，两份文档达到最快 Highway 的 1.271–1.464×。已独立复算 97,200 条计时记录的输入、调用数、结果、次序、中位数、固定对照及配对区间。 [逐项汇总](count_bytes_x86/comparison.json.gz) · [GCC 原始数据](archives.md) (`count_bytes_x86/gcc-samples.tar.gz`) · [Clang 原始数据](archives.md) (`count_bytes_x86/clang-samples.tar.gz`)

前两份冻结文档在候选比较期间均有测量。选定实现后，从固定 ICUZ 提交的 README 单独提取 191 行、8,783 字节和 8,763 个非续字节，保留原始行结束符。两个最终 ELF 在 CPU 6/8 各以 5 个进程、20 轮复验，另得到 2,000 条样本。相对旧 Zev 为 1.908–1.931×，相对最快 Highway 为 1.436–1.594×。 [输入清单、逐轮数据和摘要](archives.md) (`count_bytes_x86/icuz-readme.tar.gz`)

极短长度仍有退化。自然布局下，2 字节为旧 Zev 的 0.818–0.899×，最快 Highway 比较的最低行为 Clang CPU 6 的 3 字节，0.784×。显式偏移组中，对齐的 32 KiB 比 Clang 最快 Highway 慢约 1%。GCC 制品的计数入口从 393 字节增至 571 字节，私有长路径另占 416 字节。长循环使用四组内存源 `VPCMPGTB` 与 `VPSUBB`，随后用 `VPSADBW` 归约。 [计时符号反汇编](count_bytes_x86/kernels.asm.gz)

## ICUZ 排序消费

在隔离的 ICUZ `09300211036cb174a192e0ce7e43d24d5798b67a` 和 Regexz `21755cadc3a8ec4fa24c6a122796e52af5104cca` 快照上，原固定 32 字节循环与 Zev 使用同一个 `scalar.countCodepoints` 入口。两次固定循环标签构成 A/A。ReleaseSafe 按实际调用检查路由、输入字节数和用于预分配的码点数；ReleaseFast 编译时移除计数器。每个 ReleaseSafe 标签命中所选实现 10,186 次，累计 3,360,669 个输入字节。公开排序键的 64 次堆路径及排序元素的 112 次调用均经命中核对，511/512 字节排序键走栈路径。六份完整输出各 15,148,784 字节，权重和元素字段逐字节一致。 [审计与配对区间](count_bytes_x86/icuz-summary.json)

以下数据使用同一 ReleaseFast ELF，每个核心、每个条件运行 24 轮，每轮三个独立进程，共 720 次计时。

| 调用 | CPU 6 配对比 | CPU 8 配对比 |
|---|---:|---:|
| 32 KiB 混合文本，公开计数 | 2.311× | 2.318× |
| 同一文本，完整排序键 | 0.991× | 0.998× |
| 同一文本，完整排序元素 | 1.006× | 1.004× |
| 513 字节，完整排序键 | 1.001× | 1.003× |
| 512 字节，栈路径排序键 | 0.996× | 1.000× |

直接计数的两核 95% 配对区间分别为 2.067–2.378 和 2.242–2.392，八个完整排序条件的区间均跨过持平。 [原始样本](archives.md) (`count_bytes_x86/icuz-samples.tar.gz`)

## 正确性与复现

x86-64-v3 LLVM Debug 和 ReleaseSafe 在本机及 x86 QEMU 通过 `u8/i8` 两侧保护页专项。每个执行配置测试 9,282 个切片，覆盖长度 0–129、短切片每个位置单独命中、全选、全不选，以及四组不同命中率跨多个字节计数器周期。基线 x86-64 本机和 AArch64 QEMU 的 ReleaseSafe 回退也通过。macOS 和 Windows x86-64-v3 成功交叉编译消费对象。 [测试日志](count_bytes_x86/guards.log) · [对象格式](count_bytes_x86/cross-build.txt)

从 Zev 根目录执行，输出目录需为新目录。第二套 ELF 使用 `--cxx clang++-21`。CPU 8 使用 `--processes 3`；可重复使用 `--case` 选长度，并用 `--input-offset 0`、`1` 或 `31` 指定首行载荷的地址偏移。

```sh
python3 -B tools/benchmark_count_bytes.py --highway /path/to/highway --cxx g++ \
    --build-only --output /tmp/zev-count-build
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
    python3 -B tools/benchmark_count_bytes.py --exe /tmp/zev-count-build/count-bytes \
    --cpu 6 --rounds 20 --processes 5 --output /tmp/zev-count-cpu6
```

ICUZ 实验在独立父目录下放置上述两个固定快照，目录名为 `icuz` 和 `regexz`。将本版本 Zev 的 `src/` 复制为第三个同级目录下的 `zev/src/`，并将 `bench/workloads/count.zig` 复制为 `zev/count_workload.zig`。下列命令从该父目录执行，`repo` 指向当前 Zev 工作树。

```sh
ev="$repo/docs/evidence/count_bytes_x86"
gzip -dc "$ev/icuz.patch.gz" | git -C icuz apply -
cp "$repo/bench/icuz/driver.zig" icuz/zev_driver.zig
gzip -dc "$ev/driver.patch.gz" | git -C icuz apply -
cp "$ev/count_trial.zig" icuz/
cp "$ev/build-trial.zig" icuz/build.zig
for opt in ReleaseSafe ReleaseFast; do
    (cd icuz && systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
        zig build install -j1 -Dcpu=x86_64_v3 "-Doptimize=$opt" --prefix "../$opt") || exit 1
    for arm in fixed32_a fixed32_b zev; do
        "./$opt/bin/icuz-count" verify "$arm" > "$opt-$arm.output" || exit 1
    done
    cmp "$opt-fixed32_a.output" "$opt-fixed32_b.output" || exit 1
    cmp "$opt-fixed32_a.output" "$opt-zev.output" || exit 1
done
PYTHONPATH="$repo/tools/comparison" python3 -B "$ev/measure_icuz.py" --cpu 6 --rounds 24 \
    --elf ReleaseFast/bin/icuz-count --case mixed-32768 --op elements --output row-mixed-elements
```
