# 按位置插入并写出完整块

`D.storeWithInsert(dst, value, position, inserted)` 精确写入 `D.N + 1` 个元素。位置范围为 `0 <= position <= D.N`，目标切片至少有 `D.N + 1` 个元素。位置之前的源元素写到原下标，之后的源元素写到下标加一。位置等于块宽时追加。向量和插入值均按位保留，包括浮点负零和 NaN 负载。先用 `D.load` 捕获输入向量后，可以写回与输入重叠的目标缓冲区。 [源码](../../src/block.zig) · [逐位测试](../../src/ops_tests.zig) · [重叠缓冲与保护页](../../tests/guard_pages.zig)

```zig
const D = zev.Block(u8, .{ .fixed = 4 });
var out: [5]u8 = undefined;
D.storeWithInsert(&out, .{ 10, 20, 30, 40 }, 1, 99);
// out = { 10, 99, 20, 30, 40 }
```

## 写入方式

8/16 个字节 lane 的 SSSE3 路径先把原向量写到目标偏移 1，保住最后一个源字节，再在目标偏移 0 写入一次重排的向量，最后设置插入位置。追加和在最后一个 lane 插入共用恒等排列。短宽度的寄存器插入与内存插入共享同一张表。

当 LLVM 能证明 8/16-lane 的位置只取 0 或块宽时，只需一次块写入和一次单字节写入。该证明也适用于由运行时布尔量选取的两个端点。 [短块指令与 Westmere 编码对照](insertion_store_endpoints.md)

AVX2 的 32-lane 动态路径根据插入点选择第二次 32 字节写入的起点。插入点在低半区时，先写原向量至偏移 0，再将重排结果写到偏移 1。插入点在高半区时交换两个偏移。表中的源下标因此全部落在对应的 128 位半区。动态插入值由标量写入。编译器已知插入字节为零时，重排索引直接生成零。已知非零字节时，先向后错位写出整块，只在受影响的半区复用 16-lane 插入操作，并在需要时补写低半区。这种写法适用于编码器已有 LF 常量的调用点。 [字节后端](../../src/ops/insert_x86.zig)

## 完整 Haswell Base64 编码

在 simdutf v9.6.0 的隔离副本中，Haswell 编码器已在四个换行点持有一个 32 字节寄存器、LF 和插入位置。旧 Zev `500c693` 把源寄存器写到 `out + 1`，再把 `insertAndShiftRight` 的结果写到 `out`。新臂把同一段操作交给 `storeWithInsert` 一次完成。两臂使用相同的 `void(uint8_t*, __m256i, size_t)` 桥接接口。在同一 Linux x86-64-v3 ELF 中，LLVM 21 已内联这两处接口，剩余桥调用为零。原生参考臂调用未改动的 simdutf Haswell 实现。归档记录了四处写入之间五个原始编码片段的 SHA-256。 [固定上游源码](https://github.com/simdutf/simdutf/blob/63c6779587cefaf043442fb248c594b71557336c/src/haswell/avx2_base64.cpp#L194) · [上一轮寄存器插入](position_insert.md)

宿主为 i9-13900K，Zig 0.16.0 LLVM ReleaseFast。逻辑 CPU 6、8 属于不同物理核。每个完整编码条件有 3 个进程，各执行 32 轮。四个入口交错轮换，两个 A/A 标签指向同一旧函数。每行取同轮参考耗时除以候选耗时的中位数，95% 配对区间使用 2,000 次 bootstrap。完整字节、输出长度、两侧哨兵以 Python 标准库和独立模型核验，另用非计时臂记录换行位置。75 列的 `logo.png` 命中全部 32 个位置，76 列命中八个位置，64 列全部在位置零。 [输入和复跑入口](archives.md) (`insertion_store/base64.tar.gz`)

| 输入及换行宽度 | LF32 命中 | CPU | 相对旧 Zev | 相对原生 simdutf（95% 配对区间） |
|---|---:|---:|---:|---:|
| `logo.png`，64 列 | 1,783 | 6 | 1.110× | 1.269×（1.262–1.272） |
| 同上 | 1,783 | 8 | 1.108× | 1.266×（1.262–1.274） |
| `logo.png`，75 列 | 1,522 | 6 | 1.072× | 1.061×（1.059–1.063） |
| 同上 | 1,522 | 8 | 1.072× | 1.061×（1.055–1.064） |
| `logo.png`，76 列 | 1,502 | 6 | 1.072× | 1.071×（1.069–1.074） |
| 同上 | 1,502 | 8 | 1.068× | 1.064×（1.061–1.068） |
| `node2023.png`，76 列 | 1,320 | 6 | 1.074× | 1.071×（1.070–1.073） |
| 同上 | 1,320 | 8 | 1.069× | 1.069×（1.064–1.072） |

`logo.png` 有 85,675 字节。调换 CPU 次序复测其 76 列完整编码，相对原生为 CPU 8 的 1.072×（1.070–1.075）和 CPU 6 的 1.071×（1.070–1.073）。`node2023.png` 有 75,293 字节，在首个候选冻结后首次计时，短向量追加和常量零调整后再按原输入复测。每种列宽还核对了 12 个边界及整图用例的正确性。100 / 196 字节前缀分别命中 1 / 3 次，最终 76 列的 196 字节前缀相对旧 Zev 为 0.961–0.970×，相对原生为 0.984–0.997×。

三条计时入口指向同一 ELF 中各自的编码体，旧 Zev 为 2,033 B，新 Zev 为 2,241 B，原生为 4,017 B。新编码器首个内部位置的换行分支先写入 `[out+1, out+33)`，再用一条或两条 16 字节写入修正前缀。逐条审计已绑定最终 ELF 和八份实际运行回执。 [完整编码机器码](archives.md) (`insertion_store/encoder-codegen.tar.gz`)

## 独立内存原语

旧臂使用同一版 `insertAndShiftRight` 和重叠存储，追加单独处理。手写 Clang AVX2 臂执行完整向量写入和末字节写入。每个条件均用独立标量顺序生成 N+1 字节预期，逐次检查结果和两侧各 32 字节哨兵。三条路径接收相同的运行时数据、位置和插入字节。计时覆盖 `u8/i8` 两种类型，两核各 56 条件，单行 3 进程、24 轮配对。表内按条件等权计算几何平均。[原语、输入和原始配对](archives.md) (`insertion_store/register.tar.gz`)

| 宽度 | 相对旧 Zev，CPU 6 / 8 | 相对手写 AVX2，CPU 6 / 8 |
|---|---:|---:|
| 16 字节 | 1.050 / 0.979× | 1.357 / 1.271× |
| 32 字节 | 0.999 / 0.974× | 0.968 / 1.058× |

112 行中，相对旧 Zev 有 52 行中位数低于 1，34 行区间上限低于 1。最慢是 CPU 8 的 16-lane 有符号字节块，运行时位置固定为追加、插入零，0.757×（0.754–0.770）。相对手写 AVX2 的最低行为 CPU 6 的 32-lane 无符号字节、随机位置、运行时零值，0.847×（0.843–0.925）。同一旧函数的 A/A 行中位数为 0.983–1.029×，其中一行超出 2%，即 CPU 8 的 16-lane 有符号字节、位置 7、插入零。

另将三臂的插入字节都编译为常量零，复用同一批数据和位置。在首版中，32-lane 随机位置相对旧 Zev 为 0.889× / 0.813×。最终版用 shuffle 索引直接清零，CPU 6 / 8 分别为 1.099×（1.082–1.113）和 1.117×（1.107–1.122），顺序位置为 1.012× / 1.106×。这组补测单独保存了十个分层行。 [最终字面量试验](archives.md) (`insertion_store/literal-zero.tar.gz`) · [首版原始试验](archives.md) (`insertion_store/first-literal-zero.tar.gz`) · [首版固定源码与主归档](archives.md) (`insertion_store/first-register.tar.gz`)

## 验证与复跑

Zig 值测试覆盖十种元素类型、七种固定宽度的全部位置，以及 native、capped、编译期消费、字面量与运行时字节。额外的 472 组保护页检查让 8/16/32-lane 有符号和无符号字节的 N+1 项目标贴在页首或页末。源向量分别从与目标起点相同及偏移一个字节的位置载入。x86-64-v3 的 Debug、ReleaseSafe、ReleaseFast 在真机及 QEMU 运行。基线 x86、Core 2 SSSE3、基线 AArch64 QEMU 和 x86 自托管后端执行了相关测试。Windows、macOS 和 Wasm 交叉编译了真实公共入口的消费对象。 [命令和执行记录](insertion_store/validation.txt)

最终包保存了 32,256 条动态原语计时、2,880 条字面量补充计时和 8,448 条完整编码计时。使用 Python 3.12 在 Zev 仓库根目录运行下列命令，可以从归档重算输出和配对统计。各包的 README 包含固定源码恢复和重新构建指引。

```sh
evidence="$PWD/docs/evidence/insertion_store"
out="$(mktemp -d)"
for group in register base64 literal-zero; do
    mkdir "$out/$group"
    tar -xzf "$evidence/$group.tar.gz" -C "$out/$group"
    verifier=evidence.py
    if [ "$group" = literal-zero ]; then verifier=literal.py; fi
    python3 -B "$out/$group/$verifier" verify "$evidence/$group.tar.gz"
done
```
