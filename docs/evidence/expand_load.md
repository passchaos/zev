# 精确读取的 Block.expandLoad

`Block.expandLoad(src, mask, fill)` 按 lane 从低到高消耗紧凑输入。源切片至少包含 `mask.count()` 个元素，只有这个前缀需要可读。其余 lane 得到 `fill`。源元素与填充值都保留位模式，空掩码可使用完全不可读的源地址。下面的两项紧凑输入恢复为 `{ 7, 255, 11, 255 }`。

```zig
const D = zev.Block(u8, .{ .fixed = 4 });
const values = D.expandLoad(&.{ 7, 11 }, D.Mask.fromBits(0b0101), 255);
```

初版 `49a09c1` 与寄存器 `expand` 共用通用循环。以下测试与机器码对照记录该版本。后续 x86-64 LLVM 后端为 8/16/32 个字节 lane 提供 AVX2 + POPCNT 实现。Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` 的 AVX2 32 字节 `LoadExpand` 先执行整块 `LoadU`，精确前缀对照使用 `LoadN` 和 `Expand`。[AVX2 实现、吞吐与原始样本](expand_load_avx2.md) · [Zev 实现](../../src/ops.zig) · [Highway 对应实现](https://github.com/google/highway/blob/cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66/hwy/ops/x86_256-inl.h#L9695)

同一目标的 8-lane `u32/i32/f32` 有专用前缀加载。源端四个连续元素的头尾窗口可重叠，控制表在选取后半窗口时一次补入偏移。 [32 位实测和验证](expand_load_dword_avx2.md)

## 位模式与访问边界

10 种整数和浮点元素类型与 1、2、4、8、16、32、64 七种固定宽度全部组合，由独立标量 rank 计算预期，对返回值比较原始位。浮点覆盖源负零、带 payload 的 NaN 和不同的 NaN 填充值。另以编译期消费对象核验 fixed、native 和 capped 宽度。

保护页试验对 `u8`、`u64` 的 1/2/4/8 lane 穷举掩码，对 16/32/64 lane 核对空、满、首末、稀疏和稠密掩码。每种都读取紧贴可读页首或页末的精确前缀，并检查声明较长、仅前缀可读的切片。后者在空掩码时整段位于不可读页。每个执行配置共检查 598 个类型、宽度和掩码组合，包含 1,794 次受边界约束的加载。x86-64-v3 LLVM Debug 和 ReleaseSafe 在本机与 QEMU 通过，基线 x86 本机与基线 AArch64 QEMU 的 ReleaseSafe 路径通过。Windows、macOS、Wasm 和 AArch64 消费对象完成交叉编译。 [测试记录](expand_load/validation.txt)

ReleaseFast x86-64-v3 下，以 `a83c207` 为基线，对既有寄存器 `expand(u8×32)` 和 `expand(f32×4)` 的两个公开消费探针交叉检查。2,338 字节的 `.text`、272 字节的两个只读常量节以及 `.text` 的重定位均相同。探针、比较脚本和分节哈希保存在归档的 `probes/` 中。 [输入与复验材料](archives.md) (`expand_load/arrow-fixtures.tar.gz`)

## Apache Arrow 字典索引

使用 Apache Arrow 官方 integration JSON，固定 `arrow-testing` 为 `735ae7128d571398dd798d7ff004adebeb342883`。该版本由 Arrow-rs `52920f946cf8aa038d04fe432e77889f8253b7ce` 的 testing 子模块固定。独立 Python 读取索引列的 VALIDITY 与 DATA，生成密集有效索引及预期逻辑字节。Zig 消费探针从缓冲区尾部逐块恢复原列，每次传入的切片恰好等于当前掩码的有效元素数。同一缓冲区容纳紧凑输入和展开输出，检查最终读游标、两侧哨兵及全列字节。索引列的有效性决定是否消费一个索引，包含指向空字典值的有效索引。

| 官方列 | 原始行 | 紧凑输入 | 指向空字典值的有效索引 |
|---|---:|---:|---:|
| 有符号 8 位索引 `dict0` | 17 | 7 字节 | 4 |
| 无符号 8 位索引 `f0` | 17 | 8 字节 | 5 |

两列的七种宽度均通过 x86-64-v3 原生 Debug、ReleaseFast 及 AArch64 QEMU ReleaseSafe。这里测的是从紧凑索引恢复逻辑列的操作。源 JSON、Git blob、Apache-2.0 许可、各行和输出哈希均在归档中。 [Arrow 固定夹具](archives.md) (`expand_load/arrow-fixtures.tar.gz`)

从本提交的 Zev 根目录执行。解包后即可从官方 JSON 重算标量预期，再调用公共 Zev API。

```sh
repo="$PWD"
out="$(mktemp -d)"
tar -xzf "$repo/docs/evidence/expand_load/arrow-fixtures.tar.gz" -C "$out"
(cd "$out" && python3 -B prepare.py --verify)
zig run -OReleaseSafe --dep zev "-Mroot=$out/probe.zig" \
    -OReleaseSafe "-Mzev=$repo/src/root.zig"
zig test -fllvm -lc -OReleaseSafe -target x86_64-linux-musl -mcpu=x86_64_v3 \
    --test-filter expandLoad --dep zev -Mroot=tests/guard_pages.zig \
    -OReleaseSafe -target x86_64-linux-musl -mcpu=x86_64_v3 -Mzev=src/root.zig
```
