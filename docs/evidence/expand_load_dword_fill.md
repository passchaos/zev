# 32 位精确展开的首窗口填充

对于 4–7 个有效值，尾部四元素窗口始终包含密集输入的第 4 个值。首部窗口的 lane 3 因此可以放填充值。表中 rank 0–2 指向首窗口，rank 3 及之后指向尾窗口，未选中输出指向 lane 3。1–3 个值也把填充值放在 lane 3。一次 `VPERMD` 同时完成重排和填充。实测 ELF 的两个部分掩码分支各有一次 `VPERMD`，16 字节尾窗口在寄存器内拼接。 [实现](../../src/ops/expand_x86.zig) · [ELF 指令](archives.md) (`expand_load/dword-fill-head.tar.gz`)

## 公开入口

Zig 0.16.0 ReleaseFast 在同一 x86-64-v3 ELF 中链接 `2e3d3a0` 和候选的公共入口。两条 A/A 标签使用同一旧版函数。Clang 21 构建 Highway `cf2ce3b1` 的 `LoadN + Expand` 和 `MaskedLoad + Expand`。四个逻辑核各测三进程、每进程 50 轮。CPUID.1A 确认为 P 核 6/8、E 核 18/20。每条路径在真机验证全部 256 个掩码的页首和页末，候选在 QEMU 8.2.2 同样通过。每个计时批次核对完整输出。 [源码、输入和计时](archives.md) (`expand_load/dword-fill-head.tar.gz`)

| 输入 | P 核相对旧 Zev | E 核相对旧 Zev | P 核相对较快 Highway | E 核相对较快 Highway |
|---|---:|---:|---:|---:|
| 两列 cuDF | 1.004–1.024× | 1.226–1.293× | 1.007–1.168× | 1.697–1.779× |
| 独立空页列 | 0.992–1.000× | 1.130× | 1.041–1.056× | 1.365–1.388× |
| 256 块，50% 密度 | 1.112–1.115× | 2.280–2.311× | 0.977–1.121× | 1.933–1.950× |
| 4,096 块，50% 密度，独立种子 | 1.092–1.100× | 1.448–1.458× | 0.591–0.597× | 1.264–1.270× |

表中比值取配对中位数，Highway 每轮使用较短耗时。4,096 块的长位图保留了 P 核上的主要差距。全空输入相对旧 Zev 的中位数在四核均为 1.000×。单块调用时，旧 ELF 的空和满掩码与 Highway 的耗时差异随分支落点反转。短 gather 原型在 P 核部分混合数据上更快，在两个 E 核的真实列上为旧 Zev 的约 0.30×。原型归档含 gather、掩码加载与其他精确窗口的分层计时。 [原型和原始数据](archives.md) (`expand_load/dword-fill-head.tar.gz`)

## 完整 Arrow-rs 读取

同一 ELF 在原有填充桥接点切换旧 Zev 与本版。复用两列 cuDF、同数据的 PLAIN 对照和独立 Apache 空页文件，在四个核测量 257、1000 两种批长。24 个条件均核对有效位图和有效值。以同轮两个旧版标签的平均耗时为基准，完整读取的配对中位数在 cuDF 为 1.000–1.009×，PLAIN 为 0.999–1.006×，独立空页为 0.995–1.004×。E 核各行中位数为 1.001–1.006×。计时波动内仍待确认完整读取收益。 [真实读取构建、验证和采样](archives.md) (`expand_load/dword-fill-reader.tar.gz`)

## 复跑

ReleaseSafe 的 `test-core test-memory` 通过 65 项，包括三个 32 位类型的逐位值验证和只有有效前缀可读的保护页用例。x86-64-v3 Debug 的定向值测试在真机通过，保护页在真机和 QEMU 通过。

在 Zev 根目录执行。归档固定上一版提交和候选差异，`build.sh` 核对 Highway 提交。原型数据可在子目录按同样方式重算。

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/dword-fill-head.tar.gz" -C "$out"
cd "$out"
sha256sum -c SHA256SUMS
python3 -B summarize.py measured | diff - measured/summary.txt
(cd prototype && python3 -B summarize.py measured | diff - measured/summary.txt)
bash build.sh "$repo" /path/to/pinned/highway
bash run.sh repeated
```
