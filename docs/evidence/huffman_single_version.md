# 真实 Huffman 单版本负对照

本批落实设计 §7.3：查表密集的 Huffman 内核可以保留一个版本，不要求每个函数都多版本化。普通 Zig 函数通过切片 ABI 接收 Zstd 权重编码、四条压缩流、四个长度和输出切片。交付组显式 `cases = .{}`，实验组单独声明 x86_v3 / arm_i8mm，均没有 prefer_from。

## 源码与语义

内核复用 Vort `e3146d052d12469dee4a54a6524ccc883a14225b` 的实际四流 x2 解码器、反向 bit reader 和 reservoir。运行时源码、原文件摘要和 MIT 许可保留在 [vort_huffman/](../../bench/reference/vort_huffman/)，详见 provenance.json。原语料对应的历史实验继续作为来源记录；本批重新生成并执行自己的同契约负载。

边界使用普通切片，不把 Vort 内部 Tree/Request/opaque 指针穿过生成的 ABI。Tree 在调用内从规范权重编码还原；四个输入长度必须与 blob 完全一致。零长度流、无效四段输出几何形状、非法树元数据在写入前拒绝。损坏流的返回值为 0，可能保留已解码前缀，沿用来源解码器的错误语义。输入和输出不重叠。

新测试发现来源表构建器在均匀七位树上遍历 `min_bits .. target_bits-min_bits+1` 会得到倒置范围。现在仅在范围非空时填第二符号 rank；当第二个符号无法放入表宽时，直接使用单符号项。修正已单独记入来源摘要，不修改编译器，也不更换解码算法。

x86 严格指令审计还发现基线的非零 trailing-zero 操作被编码为 TZCNT。来源 reservoir 有非零 sentinel，但审计仍按 BMI 指令要求拒绝；现在基线 x86 显式使用 BSF 并声明 flags clobber，BMI 对象保留 builtin ctz。修正后的 x86 baseline/v3 对象及最终程序 ISA 审计 20/20 步骤通过，见 [huffman_x86_audit.json](huffman_x86_audit.json)。[huffman_x86_widths.json](huffman_x86_widths.json) 逐个匹配实际通过审计的对象摘要：基线使用 XMM/BSF，v3 出现 YMM/TZCNT；这是交叉编译与指令证据，实际 x86 吞吐由新 CI 实验单独提供。

## 独立正确性与访存

4/4 语义测试覆盖：

- 单版本组实际为 direct、Plan 为 0 字节、explain 仅选择 base、强选未编入 x86_v3 被拒绝。
- 两种树形、24 个输出规模、8 个字节偏移，四种调用路径逐字节匹配独立的逐位前缀解码器，并检查输出前后哨兵。
- 非法长度、非法四段几何形状、截断/零位树元数据，输出保持原样。
- 四份真实 FSE 权重压缩流，与独立逐位输出匹配；完整 Zstd frame 由标准解码器还原为冻结原文。

另外的保护页检查把权重、压缩流和输出分别放在不可访问邻页之前，两种树形与 11 个尾长在 single/experimental Plan 上通过。内核只使用调用内的固定表和 reader 状态，不分配，不保存自身地址，也不共享可变解码状态。

## 冻结的真实压缩负载

[huffman_corpus/](huffman_corpus/) 将四个源文件的字节扩展到 64 KiB，使用独立 Zstd 1.6.0 level 1 编码，并完成整帧往返校验。从 frame 提取实际权重和四条压缩流；四份权重编码均为 FSE。

| 语料 | 原文来源 | 字面量输出字节 |
|---|---|---:|
| design | docs/design.md | 18,798 |
| core | src/core_tests.zig | 3,260 |
| ops | src/ops.zig | 2,137 |
| decoder | Vort x2 运行时源码 | 2,223 |

Manifest 保存原文件、扩展原文、frame、权重与流摘要。额外两个 64 KiB 合成负载分别覆盖偏斜的变长代码和均匀七位代码。该语料用于结构/性能负对照，不是默认准入的训练与独立 holdout。

## 调用路径、体积与测量

8 条路径为 baseline inline、同一实验 Plan 的 baseline/specialized 对象地址、single Plan、实验 baseline/available/planned Plan，以及允许内联的 host-native batch。single 组的入口和计划没有额外版本；实验对象地址只从真实 sealed Plan 取出。多个组共享同一个真实 Host 快照。

计时使用拥有的可变输入，指针屏障带内存 clobber；每条计时记录都检查返回总量、逐字节输出与哨兵。启动解析单独计量。六个负载各启动三个进程，每进程 32 轮交错八条路径，共 18 份记录、4,608 个计时样本。每份报告中位数、p95 与配对 bootstrap 95% 区间。

[comparison_huffman_final/](comparison_huffman_final/) 是基线 bit-scan 修正后的当前源码归档；此前探索记录保留在 comparison_huffman/ 和 comparison_huffman_before_bsf/，不当成当前发行证据。下面为三个进程中位数的中位数，单位 ns/call。

| 负载 | single Plan | 实验 baseline Plan | available Plan | native inline |
|---|---:|---:|---:|---:|
| design | 16,329.83 | 16,253.46 | 16,286.50 | 16,361.12 |
| core | 6,920.39 | 6,923.36 | 6,883.18 | 6,825.16 |
| ops | 4,206.17 | 4,204.43 | 4,145.41 | 4,131.95 |
| decoder | 4,260.19 | 4,272.61 | 4,172.44 | 4,166.67 |
| synthetic-skewed | 19,412.50 | 19,666.65 | 19,670.85 | 19,672.90 |
| synthetic-uniform | 39,118.17 | 39,466.70 | 39,527.83 | 40,263.83 |

Apple M5 Pro 上没有全面稳定收益，部分小负载的百分点变化随进程改变，较大负载仍有退化；因此交付组保留单版本，实验组不提升为默认。AArch64 这次比较是 arm_i8mm 重编，不证明 AVX2 的硬件吞吐。x86 的源码重编、指令审计与 CI 实验单独记录。

比较程序 `.text` 为 430,124 字节，包含两个组和 native 对照。single Plan 为 0 字节，编入对象仅有 base；该属性由程序元数据和归档复算共同检查。比较程序 SHA-256 为 `15417ab7fd8d2dfb42da4921e55ac89d069184b3b5b142dd3fc8237b1ee13c1d`。

最终归档包含完整命令、耗时、源码/语料/来源摘要、独立组的 ISA 报告以及原始 gzip 样本。原始记录、配对区间、进程矩阵和唯一基线决定全部复算通过。独立 ISA 报告审计单版本与实验组及其最终程序，不将 host-native 对照混入部署基线审计。

Linux x86 CI [50904594443](https://github.com/passchaos/zev/actions/runs/50904594443) 已实际运行八条路径，原始产物保存在 [comparison_huffman_x86_ci/](comparison_huffman_x86_ci/)。CPU 为 znver4，六个负载各五个独立进程、每进程 32 轮，共 7,680 个计时样本。语料、来源运行时、原始样本、配对区间及 ISA 报告全部复算通过；所有记录的源码摘要逐项匹配 `eba4bb2`。后来 build.zig 已改变，该归档是该提交的硬件执行证据，不能当作当前源码门禁。

五个进程的配对加速中位数（experimental baseline Plan / available Plan）分别为 design 1.257、core 1.554、ops 1.159、decoder 1.156、synthetic-skewed 0.975、synthetic-uniform 0.986。实际 CPU 探测选择 x86_v3，planned 仍选择 base，single Plan 仍为零字节。这些结果支持保留实验候选，尚无冻结调用分布及独立 holdout，不提升默认策略。

同一运行的 Windows 真实 FSE 测试失败，旧日志未确定具体阶段；测试现在输出语料、失败阶段及 Zstd 的具体错误。后续 Windows CI 先被附录 UTF-8 解码阻断；本机另复现了 Git 文本检出扩大冻结 input.bin 后的 EndOfStream，修正与范围见 [ci_windows_checkout.md](ci_windows_checkout.md)。

新增 baseline Linux 执行程序在真实探测下对照计数、IEEE、Castagnoli 与增量 CRC 的 8,224 个偏移/长度输入，并核对实际入口计数。55b4c2d 的 Linux CI 已实际原生运行和用 `qemu-x86_64 -cpu qemu64` 运行：原生命中三个额外档位，qemu64 全部回退到基线，两个路径全部输入通过。记录见 [restricted_execution_ci.json](restricted_execution_ci.json)，QEMU 不计为硬件吞吐。

```sh
zig build test-huffman test-huffman-memory test-huffman-audit -Doptimize=ReleaseSafe -j1
python3 tools/benchmark_huffman.py --output /tmp/zev-huffman --rounds 32 --processes 3 --audit-python /path/to/python
python3 tools/check_huffman_evidence.py
python3 tools/check_huffman_evidence.py --check-sources
```

完整设计仍需冻结其他真实调用分布、剩余平台与线程状态保证；本批只补齐明确的单版本负对照，不宣称整个设计完成。
