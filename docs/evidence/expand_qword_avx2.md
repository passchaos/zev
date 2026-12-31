# AVX2 四个 64 位 lane 的展开

64 位的每个源 lane 由相邻的两个 dword 组成。控制表始终成对选取它们，因此重排保留负零、NaN 负载和整数原始位。寄存器路径将未选中位置标成负索引，复用符号扩展后的向量选择 `fill`。精确加载路径将填充值放入第 4 个 lane。1–3 个有效值从已检查前缀取值并重排，满掩码读取 32 字节，空掩码直接填充。 [实现](../../src/ops/expand_qword_x86.zig)

## 同机原语对照

同一 x86-64-v3 ELF 链接 `d266ba0`、本版公共入口与 Highway `cf2ce3b1`。Zig 0.16.0 ReleaseFast 使用普通 `Block` 和 `Mask` 调用。Clang 21 的加载对照使用 `LoadN + Expand` 和 `MaskedLoad + Expand`，每轮取更快者，填充语义与 Zev 相同。4 核各 3 个进程，每进程 24 轮，旧版两条 A/A 标签指向同一函数。 [代码和样本](archives.md) (`expand_load/qword-avx2.tar.gz`)

| 真实列的精确加载 | 旧 Zev / 本版 | 最快 Highway / 本版 |
|---|---:|---:|
| P 核 6、8 | 2.073–2.555× | 1.212–1.307× |
| E 核 18、20 | 2.446–2.554× | 2.407–2.451× |

样本包括 Chicago 的 10,000 行 DOUBLE、cuDF 的 1,000 行小数 DOUBLE 及物理 INT64 的 `time_col_2`。驱动用 `u64` ABI 复现三列原始位，不做数值转换。另一个寄存器驱动在计时循环中以三种原生类型执行小于比较。混合谓词的 Highway / 本版在 P 核为 1.095–1.501×，在 E 核为 1.592–1.690×。 [固定输入摘要、两种驱动与逐项结果](archives.md) (`expand_load/qword-avx2.tar.gz`)

长寄存器位图循环的结果单独保留。P 核的 Chicago 为 Highway 的 0.794–0.799×，4,096 块半密度为 0.791×，二者均快于旧 Zev。LLVM 将公共 `Mask` 的四位转换降级为每块一次单字节栈写入，短 cuDF 位图仍达到 Highway 的 1.731–1.738×。4,096 块半密度的加载 A/A 在 P 核波动较大，真实列 A/A 更稳定。 [栈写入和完整分层摘要](archives.md) (`expand_load/qword-avx2.tar.gz`)

## 边界与兼容性

ReleaseSafe 核心和内存门禁通过 72 项，覆盖 `u64/i64/f64` 全部 16 个掩码的逐位比较、位图高位忽略及向量比较 lane 顺序。Debug、基线 x86 定向检查和 ReleaseFast 真机与 QEMU 保护页通过。四种填充值、NaN、负零和无穷大谓词在同一对照工作器验证。原生机器通过 Highway 掩码加载保护页，QEMU 的该对照在页末触发访问异常。两种 32 位位图入口的前后探针仍各自共用同一段机器码。 [复验源与符号回执](archives.md) (`expand_load/qword-avx2.tar.gz`)

从本仓库根目录执行。PyArrow 20.0.0 用于从已有归档中的源文件重新提取夹具。

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/qword-avx2.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
python3 -B summarize-predicate.py predicate-measured | diff - predicate-measured/summary.txt
bash prepare-fixtures.sh "$repo/docs/evidence/expand_load"
bash build.sh "$repo" /path/to/pinned/highway
./compare
qemu-x86_64-static -cpu max,enforce ./compare qemu
./predicates verify
bash run.sh repeated
```
