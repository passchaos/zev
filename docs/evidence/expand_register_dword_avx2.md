# AVX2 32 位寄存器展开

`Block.expand` 的 8-lane `u32/i32/f32` 路径复用字节展开的 2 KiB rank 表。每项是带符号的 8 位 rank，负值标记待填充 lane。符号扩展后的同一组索引用于全宽重排和填充选择。x86-64 LLVM AVX2 + POPCNT 目标使用本地 8-lane 布尔位表示。已链接循环中，对照位图入口通过 `VPMOVSXBD`、`VPERMPS` 和 `VBLENDVPS` 生成结果。使用谓词的入口从比较结果直接提取位图。 [实现](../../src/ops/expand_x86.zig) · [位掩码](../../src/mask.zig) · [机器码](archives.md) (`expand_load/dword-register.tar.gz`)

位图到 `expandLoad` 的旧版和本版探针在对象与最终 ELF 中均链接到同一段 143 字节机器码。另一个原型使用位移从标量位图构建向量符号掩码，使 P 核谓词达到 Highway 的 0.990–1.016×。该原型在位图加载入口引入向量往返，最终采用布尔位转换和带符号 rank。 [原型、测量与加载指令](archives.md) (`expand_load/dword-register-prototypes.tar.gz`)

## 同机寄存器吞吐

同一 x86-64-v3 ELF 链接 `6d22837`、候选及 Clang 21 构建的 Highway `cf2ce3b1`。输入包括预计算位图及计时循环内生成的 `u32/i32/f32` 小于谓词，填充值为运行时的零或固定 NaN 位模式。混合组含单选、半选、选七、遍历 256 掩码四种分布。每个逻辑核测 3 个进程、每进程 24 轮。每个样本按块批量调用，计时后逐位核对输出。表中区间为各条件配对中位数的最小和最大值。旧 Zev 取同轮两条 A/A 标签中的较短耗时。 [对照源码和原始结果](archives.md) (`expand_load/dword-register.tar.gz`)

| 混合输入 | P 核相对旧 Zev | P 核相对 Highway | E 核相对旧 Zev | E 核相对 Highway |
|---|---:|---:|---:|---:|
| 预计算位图 | 6.288–8.034× | 1.190–1.255× | 3.744–4.450× | 1.847–1.856× |
| 向量谓词 | 3.180–4.927× | 0.913–0.975× | 1.804–3.514× | 1.040–1.062× |

P 核为 CPU 10/12，E 核为 CPU 18/20，由 CPUID.1A 确认。全空和全满条件单独统计。相对 Highway，P/E 核位图分别为 1.200–1.242×、1.847–1.851×，向量谓词分别为 0.918–0.969×、1.047–1.062×。所有 A/A 条件中位数范围为 0.994–1.005×。P 核的比较生成掩码仍有成本差距，本节数据来自合成的寄存器循环。 [分层摘要](archives.md) (`expand_load/dword-register.tar.gz`)

## 验证与复跑

Zig 测试对三个 32 位类型穷举 256 个掩码，对值和填充值比较原始位。额外核对位图高位的忽略规则及与向量比较的 lane 顺序一致性。x86-64-v3 ReleaseSafe 的 `test-core test-memory` 通过 66 项，Debug 与基线 x86 ReleaseSafe 定向用例通过。验证工作器覆盖 4 个填充值、NaN、负零和无穷大的比较输入，在真机与 QEMU 执行。 [值测试](../../src/ops_tests.zig) · [位掩码测试](../../src/core_tests.zig)

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/dword-register.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
bash rebuild.sh "$repo" /path/to/pinned/highway
./compare verify
qemu-x86_64-static -cpu max,enforce ./compare verify
bash run.sh repeated
```
