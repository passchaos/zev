# 通用宽度 compress/expand 的逐 lane 路径收口

`760b833` 时，除 16 位 8/16-lane AVX2 与 128 位 SSSE3/AVX2 块之外，其余
(元素类型, lane 数) 组合都落到 `for (0..N)` 的逐 lane 循环。本批新增两个后端，
并把它们放在既有后端之后、逐 lane 循环之前：

* `src/ops/compact_network_x86.zig` —— 目标无关的稳定压缩/展开网络。以掩码前缀和
  得到每 lane 的位移量，再按位移的二进制位逐级做「常量置换 + 混合」，因此只需要
  SSE2（`pslldq`/`psrldq`/`pand`/`por`），在没有字节置换指令的 `baseline` 上也是
  向量路径。压缩按位移低位到高位推进；展开按高位到低位推进，并且必须清空让位
  lane，否则后续步骤会复制到过期重复值。
* `src/ops/expand_group_x86.zig` —— 超过单个表驱动块的宽度按组切分，每组复用既有
  的 `expand_x86`/`compact_sse_x86` 块原语，组间只按 `popcount(组掩码)` 递进稠密
  前缀游标，因此 `expandLoad` 仍只读 `src[0..count]`。

## 支持矩阵

`src/backend_matrix.zig` 按 `src/ops.zig`（compress/expand）与 `src/block.zig`
（`compressStore`）的真实分派顺序复算，四个 profile 的原始输出见同目录
`matrix_after_*.txt`，改动前的对照见 `before_*.txt`。

| profile | compress 剩余逐 lane | compressStore 剩余逐 lane | expand/expandLoad 剩余逐 lane |
|---|---|---|---|
| `baseline` | 16/70 | 19/70 | 49/70 |
| `x86_64_v2` | 10/70（仅 N=1） | 10/70（仅 N=1） | 21/70（N=1，以及无既有块的 N=2/4） |
| `baseline+avx2+popcnt` | 10/70（仅 N=1） | 10/70（仅 N=1） | 21/70（同上） |
| `x86_64_v3` | 10/70（仅 N=1） | 10/70（仅 N=1） | 21/70（同上） |

改动前为：`baseline` 70/70 与 70/70，`x86_64_v2` 58/70 与 58/70，
`baseline+avx2+popcnt`、`x86_64_v3` 51/70 与 48/70（compress 与 expand 两列）。

## 刻意保留的逐 lane 形状（负结果）

下述门槛全部由四核 `HEAD/candidate` 实测确定，`baseline` 是按 (op, 元素字节数,
lane 数) 分类的四核几何平均：

| op | 元素字节 | N=1 | 2 | 4 | 8 | 16 | 32 | 64 |
|---|---|---|---|---|---|---|---|---|
| compress | 1 | 0.99 | 1.92 | 1.76 | 2.63 | 4.67 | 6.69 | 8.68 |
| compress | 2 | 1.01 | 1.82 | 1.56 | 2.15 | 3.46 | 4.41 | 5.99 |
| compress | 4 | 1.05 | 1.77 | 1.56 | 1.79 | 2.62 | 3.23 | 3.90 |
| compress | 8 | 1.06 | 0.95 | 1.02 | 1.19 | 1.40 | 1.80 | 2.54 |
| store | 1 | 0.83 | 1.21 | 1.31 | 2.20 | 4.37 | 6.23 | 7.88 |
| store | 2 | 0.75 | 1.30 | 1.32 | 1.87 | 3.12 | 4.11 | 5.74 |
| store | 4 | 0.90 | 1.29 | 1.11 | 1.56 | 2.36 | 2.91 | 3.68 |
| store | 8 | 0.82 | 1.03 | 0.98 | 0.93–1.05 | 1.27 | 1.62 | 1.92 |
| expand | 1 | 0.98 | 0.99 | 0.97 | 0.97 | 2.17 | 3.44 | 4.38 |
| expand | 2 | 1.09 | 1.00 | 1.00 | 1.10 | 1.56 | 2.50 | 3.19 |
| expand | 4 | 0.87 | 1.00 | 1.02 | 0.78 | 1.18 | 1.81 | 2.20 |
| expand | 8 | 1.14 | 0.99 | 1.03 | 0.99 | 0.99 | 0.99 | 0.99 |
| load | 1 | 0.94 | 0.98 | 1.04 | 1.11 | 2.49 | 2.11 | 2.48 |
| load | 2 | 0.85 | 1.05 | 1.00 | 1.03 | 1.80 | 1.61 | 1.96 |
| load | 4 | 1.06 | 1.05 | 1.00 | 0.80 | 1.22 | 1.30 | 1.54 |
| load | 8 | 0.85 | 0.94 | 0.98 | 0.98 | 0.99 | 1.00 | 1.00 |

表中给出的只是 `baseline`；`x86_64_v2`/`x86_64_v3` 上八 lane 及以上全部由表驱动
块或分组后端接管，网络只在其下起作用。

1. **N = 1 的四种入口**。单 lane 向量只有一个元素，没有可置换的数据；逐 lane
   循环就是一次选择。把它纳入网络只会增加前缀和与后缀清零。上表 N=1 一列是同一
   份机器码的噪声读数（0.75–1.14），保留原路径。
2. **`baseline` 的 `expand`/`expandLoad` 从 16 lane 起**。八 lane 只有 0.78–1.10
   （四字节元素为 0.78/0.80，是实测退化），16 lane 起才有 1.18–4.38 的收益，因此
   SSE2-only profile 的门槛是 16 lane；N=1/2/4 依旧是「一到四次选择」。
3. **`baseline` 的八字节元素**。压缩从 2 lane 起、`compressStore` 从 16 lane 起、
   展开一律保留逐 lane：8 lane 的 store 实测 0.93–1.05（P 核 0.69、E 核 1.22，
   收益只在 E 核一侧），16 lane 起才稳定到 1.27–1.92。
4. **无既有块的 N=2/4 展开**。`expandSelected` 在该宽度展开成 1–4 条分支，LLVM 已
   转成选择，实测优于任何向量形式（0.25–0.80），因此保持原路径。

这三条限制使 `baseline` 的 `expand`/`expandLoad` 覆盖率停在 21/70——即
N ≥ 16 且元素 ≤ 4 字节的全部形状——其余仍在逐 lane 循环上。这是"覆盖率"与
"不退化"之间的取舍，按项目规则记录而不是隐藏。

## 性能

同一个 ELF 内链接 HEAD 与候选两臂（各自独立 `zig build-obj`，分别指向两棵源码树，
再用 `zig build-exe` 合并），14 轮正反交替，取中位数，掩码在 1024 个随机/边界掩码
间轮转；P 核 `6, 12`、E 核 `18, 20`。全量 70 形状 × 4 入口 = 280 kernel 的原始
CSV 为 `bench/speedup5_<profile>.csv`，A/A 对照为同批 `bench5_<profile>_aa`。

| profile | 280 kernel 四核几何平均 | 旧 204 kernel 子集 | A/A |
|---|---|---|---|
| `x86_64_v3` | 1.8740 | 2.3604 | 0.9962 |
| `x86_64_v2` | 2.0271 | 2.1538 | 0.9985 |
| `baseline` | 1.5130 | 1.4659 | 0.9936 |

`baseline` 的三次独立测量为 1.5130 / 1.5256 / 1.5071，所以上表的
汇总值可复现到 ±1%。`baseline` 的分入口四核几何平均为 compress 2.00、store 1.74、
expand 1.28、load 1.17；`x86_64_v3` 为 1.63 / 1.48 / 2.17 / 2.35。280 kernel 的平均低于旧
204 kernel 子集，是因为新增的 76 个 kernel 里有相当一部分在两臂上是同一份代码
（v3 144/280、v2 110/280、baseline 133/280 逐指令相同），比值恒为 1。

## 逐 kernel 判定与噪声

每个 kernel 的两臂都用 llvm-objdump 逐符号比对指令序列（`bench/identity.py`）：

| profile | 代码相同的 kernel | 代码变化的 kernel | 代码变化者中低于 0.95 的 | 代码变化者的最小几何平均 |
|---|---|---|---|---|
| `x86_64_v3` | 144 | 136 | 0 | 1.049 |
| `x86_64_v2` | 110 | 170 | 0 | 1.171 |
| `baseline` | 133 | 147 | 0 | 1.074 |

即**本批真正改动代码的每一个 (kernel, N) 单元都不低于 1.049**。仍低于 0.95 的
单元（v3 14 个、v2 10 个、baseline 5 个）全部是代码逐指令相同的单元，其比值只能
是测量噪声：这些单元在两臂上执行同一段机器码，且绝对差都在 0.52 ns 以内。四核
A/A 对照（两臂是同一份代码）在同一批 280 个单元上自己就有 22/280（v3，最小
0.840）、17/280（v2，0.832）、18/280（baseline，0.739）的单元低于 0.95，几何平均
0.9935–0.9978，
v3 上 `i8x8_expand` 甚至出现 0.82 ns → 0.82 ns 却报 0.917 的情况。

`x86_64_v2` 的候选目标文件在本批 `baseline` 门槛前后是同一份：280 个 kernel 全部
逐指令相同，所以 v2 的两个数字（2.1578 → 2.1538）之差只能来自测量，不能来自代码。

## 门禁

* 核心与 `*_tests.zig`：`src/core_tests.zig` 直接运行 `baseline`/`x86_64_v2`
  170 passed + 2 skipped，`x86_64_v3` 172 passed；`zig build test`（`-Dcpu=`
  三个 profile、`--release=fast`）退出码 0；含
  `ops/compact_network_tests.zig` 对 10 类型 × 7 lane 的穷举/随机掩码差分。
* 保护页：原生 `50/50`（v3）、`48+2 skipped`（v2、baseline）；QEMU
  `-cpu Haswell` `50/50`、`-cpu Nehalem` 与 `-cpu qemu64` `48+2 skipped`。
  覆盖 `compact/network_guard.zig` 的 70 形状、前置/后置 `PROT_NONE` 与
  `PROT_READ` 只读后缀。
* 严格 ISA：`tools/check_compact_network_codegen.py` 对两个 fixture 逐 profile
  审计（`isa_audit.x86.verify`），四个 profile 全部 PASS；network fixture 的
  147/200 kernel 全部是叶函数（0 个 `call`），并保留"AVX2 产物在 baseline 特性集
  下必须被拒"的四条负向自检。


## 独立复核（主工作区重跑，不采信子代理日志）

1. **可应用性**：`git apply -p1` 到干净 `git archive 760b833` 树通过，`diff -r` 与子代理工作树一致。
2. **单测**：`src/core_tests.zig` 在 `x86_64_v3` **172/172**，`x86_64_v2` 与 `baseline` 各
   `170 passed; 2 skipped`；`zig build test` **exit 0**。
3. **保护页**：`tests/compact/network_guard.zig`（覆盖全部 70 形状，前导/尾随 `PROT_NONE` +
   只读后缀）原生三档各 **1/1 通过**；`x86_64-linux-musl` 交叉构建后 QEMU
   `-cpu Haswell` / `Nehalem` / `qemu64` 亦各通过。
4. **严格 ISA 审计（真实 `isa_audit.x86.verify` + `iced_x86`）**：
   - `network` 夹具：`baseline` 147 内核 / 81,507 条指令、`x86_64_v2` 200 / 85,333、
     `baseline+avx2+popcnt` 200 / 42,750、`x86_64_v3` 200 / 42,729 — **四档全部 PASS、0 `call`**。
   - `dispatch` 夹具：280 内核、四档 PASS；AVX2 档位的 29 个 `call` 来自既有后端的
     out-of-line 冷页边界助手，新代码所在的 `network` 夹具为 0 `call`。
   - 4 项负向自检（AVX2/v3 对象在 baseline 特征集下）全部按预期被拒绝。
5. **原始 CSV 独立重算**（280 内核 × 4 核，`min` 语义与子代理一致）：
   `x86_64_v3` **1.8740×**、`x86_64_v2` **2.0271×**、`baseline` **1.5130×**，与自报一致。
   低于 0.95 的内核数 14 / 10 / 5，与自报一致。
6. **对「代码未变的单元才是噪声」这一核心论断的独立验证**：不复用其 `identity.py`，
   我自己用 `llvm-objdump` 归一化（去注释、把 `0x... <sym+off>` 与立即数统一替换）逐符号比对，
   再与 CSV 里低于 0.95 的内核求交：`x86_64_v3` 11/11、`x86_64_v2` 6/6、`baseline` 4/4
   全部是**指令序列相同**（仅链接地址不同）的单元。上一轮点名的
   `f64x8_load` / `i64x8_expand` / `u64x8_load` / `i64x8_load` / `f64x8_expand` /
   `u64x16_expand` / `i64x16_expand` 在 baseline 上均已回到标量路径且与 HEAD 同码
   （0.978 / 1.015 / 0.992 / 0.998 / 0.989 / 1.028 / 1.018），此前的 0.53–0.69× 回归消失。
7. **仍未建立**：与 Highway/Fearless 的同契约对照。子代理明确声明
   `hn::Compress`/`hn::Expand` 的 mask/`fill` 契约与读取边界保证不同，无法在不编造对照的前提下
   适配——这一判断我认同，因此本里程碑**不声称超越外对照**，只声称库内加速与正确性。
