# 8/16 字节块的端点插入

`storeWithInsert` 的位置范围是 0 到 N。若 LLVM 在内联后能证明位置的低位为零，则位置必为 0 或 N。块写到偏移 1 或 0，插入字节写到相反一端。这条路径适用于 SSSE3 的 8/16-lane `u8` 和 `i8`，包括编译器看得到的运行时选择 `if (append) N else 0`。 [公开入口](../../src/block.zig) · [x86 后端](../../src/ops/insert_x86.zig)

两种端点入口的 x86-64-v3 ReleaseFast ELF 都只有一次源块读取、一次块写入和一次字节写入，零 shuffle、零调用、零条件分支。直接传入任意运行时位置时，候选和 `a1d5e57` 的指令序列相同，仍使用一条 shuffle。 [原语 ELF 摘要和逐入口指令](archives.md) (`insertion_store_endpoints/endpoints.tar.gz`)

## 同机原语对照

i9-13900K 的逻辑 CPU 6 和 8 各测 24 轮 × 3 进程。每个 fixture 有 256 个相同的向量和运行时插入字节，其中 0、16、128 或 256 个位置是追加，其余为前插。守护布局检查每个结果的两侧哨兵，连续布局检查整段输出的两侧哨兵。每轮配对计时，报告旧 Zev 耗时除以候选耗时的中位数。两条 A/A 入口使用同一旧函数。

| 块宽 | 守护布局 | 连续布局 |
|---|---:|---:|
| 8 字节 | 1.043–1.124× | 1.037–1.045× |
| 16 字节 | 1.079–1.135× | 1.079–1.085× |

表中 32 个端点条件的 95% 配对区间下界均大于 1。同一输入若把预先解码的普通位置直接传进独立入口，32 行中位数为 0.997–1.002×。另一份原语归档还覆盖任意位置、静态追加、两种符号类型和跨缓存行布局。 [端点样本](archives.md) (`insertion_store_endpoints/endpoints.tar.gz`) · [完整原语矩阵](archives.md) (`insertion_store_endpoints/register.tar.gz`)

完整原语矩阵中，8 字节任意位置的最慢行是 0.811×，该入口只在指令地址和表引用的相对位移上有差异。使用同一 ELF，调换两核顺序，对四个低值用例各延长到 262,144 次调用每样本，再测 4 进程 × 32 轮。八行中位数为 0.988–1.001×，其中最慢行的区间为 0.974–0.999×。 [低值复测](archives.md) (`insertion_store_endpoints/dynamic-repeat.tar.gz`)

## 完整 Westmere Base64

在 simdutf v9.6.0 的同一 ELF 中比较三个完整编码器。两条私有编码器分别将四处 16 字节换行写入替换为上一版或本版 Zev 的公共入口。第三条调用 simdutf 原生 Westmere 实现。用 Clang 21 和 Zig 0.16.0 内联桥接，保留原编码、12 字节循环及标量收尾。各条路径与独立 Base64 预期逐字节核对，并检查输出长度和两侧哨兵。每个计时条件有 3 个进程、各 32 轮。 [simdutf 固定源码](https://github.com/simdutf/simdutf/blob/63c6779587cefaf043442fb248c594b71557336c/src/westmere/sse_base64.cpp)

| 输入与列宽 | LF16 命中 | 相对上一版 Zev，两核 | 相对 simdutf 原生，两核 |
|---|---:|---:|---:|
| `logo.png`，64 | 1,783 | 1.000–1.005× | 1.029–1.036× |
| `logo.png`，75 | 1,522 | 0.997–0.999× | 1.028× |
| `logo.png`，76，含反序复测 | 1,502 | 1.000–1.002× | 1.027–1.030× |
| `avx512_dark.png` 留出图，76 | 1,210 | 0.997–0.999× | 1.025–1.028× |

完整图片相对上一版 Zev 的 10 行中有 9 行的 95% 区间跨过 1。75 列 CPU 6 为 0.997×，区间为 0.994–0.9997×。76 列的 52 字节前缀没有命中替换位置，两核相对原生为 0.992–0.993×。100 和 196 字节前缀分别命中一次和三次，76 列相对原生为 1.009–1.015×。所有完整编码结果均在 i9-13900K 上测量。 [76 列与留出数据](archives.md) (`insertion_store_endpoints/westmere76.tar.gz`) · [64/75 列数据](archives.md) (`insertion_store_endpoints/westmere64-75.tar.gz`)

## 复跑

Zig 0.16.0 的 `zig build test-core test-memory -Dcpu=x86_64_v3 -Doptimize=ReleaseSafe -j1 --summary all` 通过 65 项测试。对 `storeWithInsert` 的定向值测试和保护页测试在相同目标的 Debug、ReleaseFast 通过。Core 2 SSSE3 的 ReleaseSafe 保护页程序在 `qemu-x86_64-static -cpu core2duo,enforce` 通过。

新增保护页用例覆盖 `u8/i8`、8/16 字节、两端插入、两侧页边界及两种源目标重叠偏移，共 32 种组合。带行号的 ReleaseSafe 测试反汇编中，这些组合各包含一次来自端点分支的块写入和一次字节写入。

归档保存输入和预期、配对样本、源码摘要及构建配方。分别解包后，由对应的 `evidence.py verify` 重算字节预期和统计。普通原语归档需要本仓库的固定 Git 对象才能重新构建，Westmere 归档包含其固定源码。

```sh
evidence="$PWD/docs/evidence/insertion_store_endpoints"
out="$(mktemp -d)"
for group in register endpoints westmere76 westmere64-75; do
    mkdir "$out/$group"
    tar -xzf "$evidence/$group.tar.gz" -C "$out/$group"
    python3 -B "$out/$group/evidence.py" verify "$evidence/$group.tar.gz"
done
tar -xzf "$evidence/dynamic-repeat.tar.gz" -C "$out"
python3 -B "$out/register/probe.py" verify --inputs "$out/register/inputs" --run "$out/measured"
```
