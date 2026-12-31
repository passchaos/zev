# AVX2 极短字节计数

`countIf(u8/i8)` 对 0–3 字节直接按元素求值。4–15 字节用两次精确的 4 或 8 字节加载，把尾段放低位、首段放高位。这样低 `len` 个 lane 恰好覆盖整个输入一次，只需按长度截断一个掩码再计数。例如 5 字节 `abcde` 排列为 `bcdeabcd`，有效的五项是 `bcdea`。16–31 字节用独立的 XMM 操作统计整个尾段及尚未覆盖的首段字节。

32–128 字节直接使用末组归约。129–256 字节先计数四个完整向量，再归约末组。257–1023 字节共用长输入的四组字节累加器。每个累加器最多处理七批，此时四组相加的每个字节最多为 28，可以合并后一次执行 `VPSADBW`。从 1024 字节起使用对齐的长输入循环，扩宽以前分别保留四组累加器。

## 对标口径

i9-13900K、Zig 0.16 LLVM ReleaseFast x86-64-v3。以非 UTF-8 续字节计数为谓词。每个 ELF 包含两次指向同一 `cfe383e` 函数的 A/A 标签、候选和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` 的两个 AVX2 对照，分别使用掩码计数和分批字节归约。GCC 13.3 和 Clang 21 各构建一套 Highway 入口。每个条件按各进程耗时中位数的中位数，选定同 ELF 最快的 Highway 入口，再按轮次配对。

冻结文档中截取所有不超过 31 字节的行，保留每行原始字节、顺序和换行。训练文档的短行子集含 261 行、1,978 字节、1,844 个非续字节。验证文档的短行子集含 85 行、551 字节、461 个非续字节。两份完整文档和两个短行子集都参加过候选比较。

| 自然输入布局 | 相对旧 Zev，两核及两编译器范围 | 相对同 ELF 最快 Highway |
|---|---:|---:|
| 2 字节 | 2.000–2.023× | 1.562–1.719× |
| 3 字节 | 2.308–2.320× | 1.804–1.988× |
| 4–15 字节 | 1.249–1.511× | 1.249–1.805× |
| 16–31 字节 | 1.115–1.489× | 1.255–1.852× |
| 两份真实文档的短行子集 | 1.293–1.318× | 1.642–1.734× |
| 两份完整文档 | 1.193–1.231× | 1.566–1.748× |

自然布局的 77 个条件各运行 20 轮。每个 ELF 在 CPU 6 启动 5 个进程，在 CPU 8 启动 3 个进程。每个 ELF 另在 CPU 6 将首行起始地址模 64 固定为 0、1、63，复测 24 个条件，每条件 3 个进程各 20 轮。三组偏移中的 2 字节输入为旧 Zev 的 1.999–2.021×。每个进程对银行中的每一行先做标量比对，每个样本验证累计计数。 [逐项摘要](count_bytes_short/results.json.gz) · [GCC 原始数据](archives.md) (`count_bytes_short/gcc-samples.tar.gz`) · [Clang 原始数据](archives.md) (`count_bytes_short/clang-samples.tar.gz`)

隔离的中段循环有固定开销。自然布局下，129 字节为旧 Zev 的 0.923–0.926×。对最快 Highway 的最低行出现在 Clang CPU 6 的 1023 字节，为 0.879×。GCC ELF 中，新旧入口最终都跳到同一个长输入函数。 [实测指令](count_bytes_short/kernels.asm.gz)

## 独立显示名称复验

在候选源码确定后，从 ICUZ `09300211036cb174a192e0ce7e43d24d5798b67a` 的 CLDR 48 显示名称表重放 1–31 字节的不同 UTF-8 值。按 ICUZ 表顺序保留首次出现的值，每个值等权调用一次。61,040 条名称共 891,151 字节，包含 562,254 个非续字节。41,078 个名称含非 ASCII 字节。来源表、生成器、Unicode 许可证及银行均固定了 SHA-256。其记录与既有两份冻结文档、先前的 ICUZ README 银行和合成的 0–31 字节前缀逐字节去重比对，交集为空。 [输入清单](count_bytes_short/icuz-display-short.json) · [银行生成器](count_bytes_short/freeze_display_names.py)

| 制品与核心 | 相对旧 Zev | 相对最快 Highway | A/A |
|---|---:|---:|---:|
| GCC，CPU 6 | 1.148× | 2.526× | 1.002× |
| GCC，CPU 8 | 1.144× | 2.472× | 1.001× |
| Clang，CPU 6 | 1.149× | 2.511× | 1.000× |
| Clang，CPU 8 | 1.150× | 2.506× | 1.003× |

每行 5 个进程各运行 20 轮。自然布局、显式偏移及显示名称共 168,400 个计时样本，均已从原始归档复算计数、次序、逐进程和合并中位数、配对区间及对照选择。显示名称重放测量的是逐条计数成本。

## ICUZ 公共调用

隔离构建固定上述 ICUZ 和 Regexz `21755cadc3a8ec4fa24c6a122796e52af5104cca`。两个 Zev 版本通过相同的 `scalar.countCodepoints` 入口切换。ReleaseSafe 在每个验证标签核对了所选分支的 10,250 次命中、总字节数和用于预分配的计数。三份标签、两个优化级别的完整排序键与排序元素输出各为 15,152,560 字节，逐字节相同。六份输出 SHA-256 均为 `5e667c5fff7e4b61307438c6239f3ab827788c6593e1e5b6e9963fde49f1b7d4`。 [完整输出和配对区间](count_bytes_short/icuz-summary.json)

ReleaseFast 编译时移除审计计数器。用同一 ELF 的两个旧版标签和候选轮换次序，每个核心、输入和操作各测 24 轮，共 1,296 次计时。俄语小时简称 `ч` 和德语地区名 `Türkei` 来自该 ICUZ 显示名称表。31 字节输入沿用原集成测试的 `Résumé 2 / café` 文本形状。 [原始计时](archives.md) (`count_bytes_short/icuz-samples.tar.gz`)

| 输入 | 公开计数，CPU 6 / CPU 8 | 完整排序元素，CPU 6 / CPU 8 | 排序键栈路径，CPU 6 / CPU 8 |
|---|---:|---:|---:|
| `ч`，2 字节 | 1.818 / 1.829× | 1.024 / 1.027× | 1.006 / 1.006× |
| `Türkei`，7 字节 | 1.636 / 1.644× | 1.012 / 1.007× | 0.994 / 0.993× |
| 31 字节标签 | 1.600 / 1.600× | 1.025 / 1.002× | 0.985 / 1.007× |

短排序键走栈路径，六个区间均跨过持平。2 字节完整排序元素的 A/B 区间在 CPU 6 为 1.003–1.038，在 CPU 8 为 1.014–1.034。CPU 8 同行 A/A 为 1.019×，其区间 1.003–1.030 与 A/B 区间重叠。

## 正确性与重跑

x86-64-v3 LLVM Debug 和 ReleaseSafe 在本机及 QEMU 均通过计数和筛选保护页测试。基线 x86 本机及 AArch64 QEMU 的 ReleaseSafe 回退也通过。每个配置的计数专项检查 9,570 个切片，包括有符号与无符号字节、两侧保护页、各个短位置单独命中，以及 128–1024 字节内每个 128 字节边界的前后长度。Windows 与 macOS 的 x86-64-v3 消费对象交叉编译通过。 [测试记录](count_bytes_short/guard-tests.txt) · [目标格式](count_bytes_short/cross-build.txt)

稳定筛选与计数共用精确的成对读取。用同一 32-lane 筛选探针分别编译两个版本，8,479 字节 `.text` 和全部只读数据节逐字节一致。 [筛选探针](count_bytes_short/filter.zig) · [分节校验](count_bytes_short/filter-sections.txt)

从 Zev 根目录执行。选择新输出目录。将 `g++` 换为 `clang++-21` 可重建另一套对照。重复 `--case` 可以组合各长度和文档形状，`--input-offset` 以字节为单位指定首行实际地址模 64 的值。

```sh
python3 -B tools/benchmark_count_bytes.py --baseline-ref cfe383e --cxx g++ \
    --highway /path/to/highway --build-only --output /tmp/zev-short-build
python3 -B tools/benchmark_count_bytes.py --exe /tmp/zev-short-build/count-bytes \
    --cpu 6 --rounds 20 --processes 5 --case 2 --case 3 \
    --case training-short --case validation-short --output /tmp/zev-short-cpu6
python3 -B docs/evidence/count_bytes_short/freeze_display_names.py \
    --icuz /path/to/icuz --output /tmp/zev-display-names
python3 -B tools/benchmark_count_bytes.py --exe /tmp/zev-short-build/count-bytes \
    --cpu 8 --rounds 20 --processes 5 --bank /tmp/zev-display-names/icuz-display-short.bank \
    --output /tmp/zev-short-display-cpu8
```

在新的实验父目录准备互为同级目录的 `icuz`、`regexz` 固定快照，`repo` 为本版本 Zev 根目录的绝对路径。以下命令构建同 ELF 消费实验。

```sh
mkdir zev-current zev-previous
git -C "$repo" archive cfe383e src | tar -xf - -C zev-previous
cp -a "$repo/src" zev-current/
tar -xzf "$repo/docs/evidence/count_bytes_short/icuz-overlay.tar.gz"
git -C icuz apply ../count-entry.patch
for mode in ReleaseSafe ReleaseFast; do
    (cd icuz && systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
        zig build install -j1 -Dcpu=x86_64_v3 "-Doptimize=$mode" --prefix "../$mode") || exit 1
    for arm in previous_a previous_b current; do
        "./$mode/bin/icuz-count" verify "$arm" > "$mode-$arm.output" || exit 1
    done
    cmp "$mode-previous_a.output" "$mode-previous_b.output" || exit 1
    cmp "$mode-previous_a.output" "$mode-current.output" || exit 1
done
PYTHONPATH="$repo/tools/comparison" python3 -B row.py --elf ReleaseFast/bin/icuz-count \
    --cpu 6 --rounds 24 --case name-ru-hour-2 --op elements --output short-elements
```
