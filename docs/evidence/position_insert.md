# Block 按位置插入元素

`D.insertAndShiftRight(value, position, inserted)` 返回与输入等宽的向量。位置之前的 lane 保持原值，指定 lane 得到 `inserted`，后续 lane 取前一项，原末项丢弃。所有值按位复制，包括浮点负零和 NaN 负载。位置类型是 `std.math.IntFittingRange(0, D.N - 1)`，单 lane 时唯一合法位置是零。接口覆盖 fixed、native、capped 宽度与编译期求值。 [公共入口](../../src/block.zig) · [通用实现](../../src/ops.zig)

```zig
const D = zev.Block(u8, .{ .fixed = 4 });
const result = D.insertAndShiftRight(.{ 10, 20, 30, 40 }, 1, 99);
// { 10, 99, 20, 30 }
```

x86-64 LLVM 的 SSSE3 路径可以把待插入字节先放在 8/16-lane 寄存器的末项，再做一次字节重排。AVX2 的 32-lane 路径先让两个半区均能读取源字节 15，解决跨半区移动。位置为零时直接完成整块移位。其他位置索引一张 1 KiB 的只读表。动态插入值通过重排前后的 XOR 写到指定 lane。当 LLVM 识别到插入字节是 0–240 的常量时，有效索引 0–15 与插入标记 255 允许用饱和减法单独生成该位置的值。 [x86 后端](../../src/ops/insert_x86.zig)

## 动态寄存器原语

i9-13900K，Zig 0.16.0 LLVM ReleaseFast x86-64-v3，固定物理核对应的逻辑 CPU 6 和 8。旧 Zev `86d9755` 用只有一个零位的掩码调用 `Block.expand`。手写 AVX2 对照从运行时位置生成字节掩码，移动源向量后选择各 lane。三者接收相同的完整块、位置和插入字节，并通过相同的 C ABI 写回结果。独立标量预期覆盖两个宽度的每个位置及 256 种插入字节，共 12,288 个组合。固定边界、顺序及随机位置分开计时，包含零和高位字节。 [适配器、代码生成审计及原始计时](archives.md) (`position_insert/register.tar.gz`)

每行各有 3 个进程、24 轮配对。下表对各条件的配对中位数取等权几何平均。倍率为参考耗时除以新 Zev 耗时。原语的 80 个分层测量行对旧 Zev 为 1.381–2.264×。对手写 AVX2 有 16 行中位数低于 1，其中 4 行的 95% 配对区间上限低于 1。最低行为 CPU 8 的 32-lane 随机位置、插入零，0.974×（0.968–0.985）。A/A 的行中位数为 0.985–1.014×。

| 宽度 | 相对旧 Zev，CPU 6 / 8 | 相对手写 AVX2，CPU 6 / 8 |
|---|---:|---:|
| 16 字节 | 1.491 / 1.441× | 1.226 / 1.211× |
| 32 字节 | 1.910 / 2.124× | 1.043 / 1.015× |

## simdutf 完整 Base64 编码

在 simdutf v9.6.0 的 Haswell 编码循环中，四个换行点均已持有编码后的寄存器和 LF 位置。实验仅替换隔离副本中该插入函数的返回值。旧 Zev 先根据位置构造掩码，新 Zev 直接传入位置。上游两次重叠存储、尾块、填充及其他编码操作沿用相同源码。原生比较臂直接调用 Haswell 的 `binary_to_base64_with_lines`。LLVM 21 跨语言内联后两个桥均无残余调用。末端编码体从旧 Zev 的 2,514 B 降至 2,049 B。各臂都按 Python 标准库独立编码的预期逐字节核对长度、输出及两侧哨兵。 [上游代码](https://github.com/simdutf/simdutf/blob/63c6779587cefaf043442fb248c594b71557336c/src/haswell/avx2_base64.cpp#L106) · [完整编码机器码](archives.md) (`position_insert/encoder-codegen.tar.gz`)

| 输入、列宽 | LF32 命中 | CPU | 相对旧 Zev | 相对 simdutf 原生（95% 配对区间） |
|---|---:|---:|---:|---:|
| PNG 85,675 B，64 列 | 1,783 | 6 | 1.641× | 1.119×（1.115–1.124） |
| 同上 | 1,783 | 8 | 1.715× | 1.124×（1.115–1.140） |
| PNG 85,675 B，76 列 | 1,502 | 6 | 1.336× | 0.991×（0.989–0.996） |
| 同上 | 1,502 | 8 | 1.465× | 1.021×（1.013–1.029） |
| README 180,291 B，76 列 | 3,161 | 6 | 1.337× | 0.992×（0.991–0.996） |
| 同上 | 3,161 | 8 | 1.466× | 1.022×（1.012–1.027） |

每个完整编码行各有 3 个进程、32 轮配对。64 列的 LF 全部插入位置零。76 列在两个半区的八个位置插入。调优使用 PNG，README 在候选冻结后首次计时。交换核心顺序复测 76 列 PNG，相对原生为 CPU 8 的 1.019×（1.012–1.030）和 CPU 6 的 0.991×（0.989–0.992）。两种列宽都包含 100 / 196 字节用例，分别命中 1 / 3 次，另有 99 / 195 等边界的完整输出检查。 [输入、源码增量、调用计数及原始样本](archives.md) (`position_insert/base64.tar.gz`)

## 验证与复跑

Zig 定向测试对十种元素类型、七种固定宽度和每个位置使用标量预期，另验证 native、capped、字节常量和编译期调用。x86-64-v3 的 Debug、ReleaseSafe、ReleaseFast 在真机和 QEMU 执行。基线 x86、Core 2 SSSE3、基线 AArch64 QEMU、x86 自托管后端也运行了值测试。Windows、macOS 和 Wasm 的公开调用完成交叉编译。 [命令和输出](position_insert/validation.txt)

两份归档共保存 23,040 条原语计时和 6,144 条完整编码计时。用 Python 3.12 在 Zev 仓库根目录执行以下命令，可从原始记录重算位模式、输出和配对统计。包内 README 给出基于固定 Git 对象、输入与候选增量的重建命令。

```sh
evidence="$PWD/docs/evidence/position_insert"
out="$(mktemp -d)"
for group in register base64; do
    mkdir "$out/$group"
    tar -xzf "$evidence/$group.tar.gz" -C "$out/$group"
    python3 -B "$out/$group/evidence.py" verify "$evidence/$group.tar.gz"
done
```
