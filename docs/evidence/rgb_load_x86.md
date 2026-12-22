# AVX2 三通道解交错读取

`loadInterleaved(3)` 和带帧偏移的 `Full.loadInterleaved(3)` 在 LLVM AVX2 上为 32 字节通道向量使用同一读取路径，适用 `u8/i8` 的 32 帧和 `u16/i16` 的 16 帧。三次 32 字节加载覆盖 96 字节。128 位半部按原帧段重新配对，再用原打包掩码的逆排列和定宽混合恢复三个平面。输入只需元素对齐。

## 对标

i9-13900K，Zig 0.16 LLVM ReleaseFast 与 Clang 21，均用 x86-64-v3。每个制品含当前 Zev、`c5ccc75` 的两个 A/A 标签和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` 的直接 `LoadInterleaved3`。三种实现共用同一标量行尾。输入和三个目标平面一起测试 64 字节对齐和偏移一个元素。每个计时样本核对所有平面、源数据和哨兵。

40 个形状覆盖单块、单块加一个像素、640/768/1920/3840 像素行和 16,384–1,048,576 像素的较大工作集。CPU 6 为每个形状运行 5 个进程各 24 轮，CPU 8 为 3 个进程各 16 轮。模式轮转并反转顺序。

| 格式与长度 | 相对旧 Zev，两核范围 | 相对 Highway，两核范围 |
|---|---:|---:|
| RGB8 单块及单块加一像素 | 3.787–5.449× | 1.071–1.159× |
| RGB16 单块及单块加一像素 | 2.332–3.146× | 1.230–1.320× |
| RGB8，640–3840 像素行 | 7.162–8.815× | 1.063–1.146× |
| RGB16，640–3840 像素行 | 3.659–5.036× | 1.117–1.309× |
| RGB8，16,384–1,048,576 像素 | 2.782–5.336× | 0.961–1.009× |
| RGB16，16,384–1,048,576 像素 | 1.656–2.912× | 0.912–1.030× |

26,880 个样本的哈希、顺序、对齐和配对统计均已复算。A/A 配对中位数范围为 0.996–1.005×。相对 Highway 的最低行来自 RGB16 的 65,536 像素、偏移一个元素用例。 [CPU 6 汇总](rgb_load_x86/cpu6-summary.json.gz) · [CPU 6 样本](rgb_load_x86/cpu6-samples.ndjson.gz) · [CPU 8 汇总](rgb_load_x86/cpu8-summary.json.gz) · [CPU 8 样本](rgb_load_x86/cpu8-samples.ndjson.gz)

CPU 6 ELF 的 RGB8 计时入口从 1,047 字节降至 219 字节，RGB16 从 625 字节降至 204 字节。两种解交错网络各用三条 `VPSHUFB`，并用定宽混合与对齐恢复各通道。用相同的探针、目标和编译器分别重编旧版与候选的 RGB8/RGB16 交错写入，`.text` 逐字节相同。 [反汇编](rgb_load_x86/load.asm.gz)

x86-64-v3 LLVM Debug 与 ReleaseSafe、x86-64-v2 LLVM ReleaseSafe 和 AArch64 QEMU ReleaseSafe 的布局测试均通过。新增覆盖 `u8/i8/u16/i16` 的编译期求值、输入两侧保护页和帧偏移 0、1。

## 重跑

从 Zev 仓库根目录执行，两个输出目录需为新目录。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_rgb_load.py --highway /path/to/highway --cxx clang++-21 \
  --cpu 6 --rounds 24 --processes 5 --output /tmp/zev-rgb-load-cpu6
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 -B tools/benchmark_rgb_load.py --highway /path/to/highway --cxx clang++-21 \
  --cpu 8 --rounds 16 --processes 3 --output /tmp/zev-rgb-load-cpu8
```
