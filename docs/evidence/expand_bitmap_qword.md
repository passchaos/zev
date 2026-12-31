# 64 位整段位图展开

`expandBitmapInto` 的 AVX2 + POPCNT 路径按四位处理 `u64/i64/f64`。32 行的混合组用一个 32 位位图字驱动八次重排，每次取密集游标前的四个元素。后缀表从第 `4 - popCount(mask)` 个 lane 开始取值。组开始时至少还有 32 个密集元素，因此每次加载位于同一个已验证输入内。较短前缀每次从位图字节取高、低四位，调用精确前缀读取。两个循环直接使用位图整数。连续全满和全空段共用原有的复制及填充路径。 [整段实现](../../src/bitmap_expand.zig) · [后缀控制表](../../src/ops/expand_qword_x86.zig)

## 整段展开对照

同一 x86-64-v3 ELF 比较 `09e75e4`、本版公共检查入口、使用 4-lane `Block.expandLoad` 的倒序循环，以及 Clang 21 构建的 Highway 和 Arrow C++ 20.0.0。每轮选择三个 Highway 适配器中的较快水平，分别覆盖精确加载、掩码加载和完整后缀窗口重排。Arrow C++ 原样调用 `SpacedExpand` 并按其契约检查有效位置。Zev 入口完成范围、置位数和重叠检查。4 核各 3 个进程、24 轮，每样本重新准备原地密集前缀和独立目标，然后核对结果及两端哨兵。 [构建、指令和采样](archives.md) (`expand_load/bitmap-qword-bulk.tar.gz`)

| 原地输入 | 发布版 / 本版 | 较快 Highway / 本版 | Arrow C++ / 本版 |
|---|---:|---:|---:|
| 131,075 行，50% 随机 | 9.263–10.114× | 2.296–2.704× | 7.037–7.607× |
| 1,048,579 行，50% 随机 | 9.015–10.954× | 2.422–2.569× | 7.362–7.686× |
| 1,048,579 行，连续段 | 1.737–1.788× | 1.049–1.078× | 0.988–1.005× |
| Chicago DOUBLE 10,000 行 | 3.375–5.401× | 2.829–3.028× | 6.797–7.575× |
| cuDF 原生 DOUBLE、INT64 两列 | 1.936–2.157× | 1.545–1.854× | 3.631–3.815× |

百万行半密度相对逐块调用公共 `expandLoad` 为 2.335–2.353×。旧版两条 A/A 标签指向同一函数，表中旧版每轮取较快标签。Chicago 的原地 A/A 在 P 核波动较大，完整读取与小批次结果另列。两份 32 位公开整段探针在同一对象共用 519 字节机器码。 [分层结果与兼容性探针](archives.md) (`expand_load/bitmap-qword-bulk.tar.gz`)

## 原生 Arrow-rs 读取

固定 Arrow-rs `52920f946`。同一 ELF 和同一读取器在物理 INT64 或 DOUBLE 的填充点切换两个桥接对象，比较 `09e75e4` 的通用整段路径与本版。两个旧版标签引用同一函数。所有 32 个计时条件均逐项核对 Arrow 类型、有效位图和有效元素的原始 64 位模式。另有九个定向检查覆盖非零偏移、字节非对齐位图及失败输入。 [读取器、指令回执与原始结果](archives.md) (`expand_load/bitmap-qword-reader.tar.gz`)

| 原生输入 | 配对中位数，四核 |
|---|---:|
| Chicago DOUBLE，10,000 行 | 1.156–1.394× |
| cuDF DOUBLE，1,000 行 | 1.018–1.047× |
| cuDF Time64 微秒，1,000 行 | 1.016–1.032× |
| 80,000 行 DOUBLE 和 INT64 双列 PLAIN，批长 1,000 | 1.692–1.987× |
| 80,000 行 DOUBLE 和 INT64 双列 PLAIN，批长 4,096 | 1.850–2.283× |

固定种子 PLAIN 控制的每列有 20,095 个空值，浮点列含负零和 NaN 负载。Chicago 和 80,000 行控制各测 144 个配对轮次，候选每轮均快于两条旧版标签。 [原始文件固定摘要及生成器](archives.md) (`expand_load/bitmap-qword-reader.tar.gz`)

## 复跑

ReleaseSafe 核心与内存门禁通过 72 项。整段测试覆盖十种元素类型、全部位图字节、不同位偏移、精确前缀别名、独立目标和错误回滚。Debug 定向测试、ReleaseFast 真机与 QEMU 的输入、位图和输出保护页，以及基线 AArch64 和大端 PowerPC64 的 QEMU 回退全部通过。 [逐位测试](../../src/bitmap_expand_tests.zig) · [保护页](../../tests/guard_pages.zig)

原语归档沿用先前的 64 位源文件，按两个半字节合并为一个低位优先的有效字节。有效值保持原位模式，空槽统一置零。 [提取和逐位原语预期](archives.md) (`expand_load/qword-avx2.tar.gz`)

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/bitmap-qword-bulk.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
bash prepare-fixtures.sh "$repo/docs/evidence/expand_load/qword-avx2.tar.gz"
bash build.sh "$repo" /path/to/pinned/highway /path/to/pyarrow/package
bash run.sh repeated
```
