# 真实负载的语义与执行路径

本批将设计 §7.3 的三类内核适配为普通 Zig 函数。样例放在 `bench/workloads/`，没有将 ICUZ/Vort/Hetu 变成 Zev 的运行时依赖。这里验证来源工程的核心计算契约，不代表三个工程已切换到 Zev，也不提供吞吐或默认性能策略成绩。

## 来源

| 来源文件 | 当时 HEAD | 文件 SHA-256 |
|---|---|---|
| icuz/src/unicode/scalar/root.zig | 427c1f26f9ba68c0dd50fe7d7ba5d1409c3deb60 | 0c43d5afcf8a57caf66a6789121c1def8b518fba386ce40ca8c71d3237204d8e |
| vort/src/checksum/crc32_pclmul_object.zig | e3146d052d12469dee4a54a6524ccc883a14225b | 5ccd1a6d0dd29796dfa02908544c19053c14de2debcffa5fe5331388d2d45a3f |
| vort/src/checksum/crc32c_sse42_object.zig | e3146d052d12469dee4a54a6524ccc883a14225b | 030540c5b81b83f3bb1331ca1534195b993086db4216bcb3cc3c53d1e920cb2a |
| hetu/src/runtime/decision/clef/lexical.zig | 949cc32baf7768f35dd3843fbb4dca068ddcf122 | 3fb3443ee9a69adbd09f420407be6d1906c4079dc0cc6fe76f909f32aa8fb996 |

来源的文件内容以摘要为准；工作区源文件可能包含当时 HEAD 之后的改动。

## 契约与覆盖

`countStarts` 保留 ICUZ `countCodepoints` 的字节判定：统计非续字节，不执行 UTF-8 校验。8320 组偏移/尾长与独立逐字节 oracle 比较，另验证中文和四字节码点。普通 direct 与预解析 Plan 得到相同结果，真实入口计数证明选中的函数被调用。

IEEE CRC-32 与 Castagnoli CRC-32C 分别注册为 `ieee` 和 `castagnoli`。IEEE 专用入口复用 Vort 四路折叠算法，用 Zev `carrylessMul` 发出 PCLMUL，声明 `requires_len = 128`。CRC-32C 专用入口使用独立 SSE4.2 对象和独立多项式。每类验证 8224 组偏移/长度，以及将一次输入拆成两段的增量更新；短于 128 的 IEEE 调用回到基线。`123456789` 分别得到 `cbf43926` 和 `e3069283`。

词向量均值输入是 BF16 行和 token 下标，按每列的 token 顺序用 f64 累加，转换为 f32 后按 BF16 nearest-even 规则舍入。向量化跨列进行，不改变每列的累加顺序。native 与固定 8 lane 两种实现均与独立逐列 oracle 逐位比较，覆盖 1..65 列、四个元素对齐偏移、完整块和尾列、抵消、符号零、次正规数、无穷、NaN 和舍入边界。前后哨兵保持不变；非法几何、空 token 和越界 token 返回 0，输出不变。输出与输入权重必须不重叠。

另用未启用调用计数的独立组验证只读 Plan：四个线程共享一个预解析计划，各调用 2048 次并得到正确结果。热点调用没有探测、分配或锁；启用计数的诊断组不用于这一并发测试。

所有新增 case 都没有 `prefer_from`。默认 planned 策略保留基线，available 只用于验证合法版本。尚无校准证据，因此没有把任何额外实现提升为默认。

后续计数候选现在显式使用 `arm_neon` 和 `countOptimized`：它只要求已部署的 NEON 基线，采用 UADDLV widened sum、双块循环和短标量路径。原 `countStarts` 保留通用实现。新候选及计划实验见 [comparison_count.md](comparison_count.md)，仍未提升为默认；新保护页步骤 `test-workloads-memory` 覆盖三种字节分布和全部尾长。

## 指令归属修正

本批第一次 x86 多档审计被严格拒绝：仅有 PCLMUL 的组件被归属到含 AVX/BMI2 的 v3 panic 格式化助手。实际基线调用闭包没有到达这些助手。

原因是独立对象中的同名助手可能具有相同 opcode/register 形状，却在链接后调用不同地址。现在各组/档位的 FullPanic 回调独立命名；对名称和形状匹配的孤立助手，归属前检查它的整个调用闭包是否满足该组件 ISA。ABI 入口的可达闭包始终纳入最终严格检查，不能通过过滤助手绕过非法指令。错误信息同时标明被审计的 profile。

修正后 x86 baseline/v3、仅 PCLMUL、仅 SSE4.2 三类额外对象和最终产物审计通过。初次拒绝与最终收据归档在 [real_workload_audit.json](real_workload_audit.json)。

## 验证与限制

本机 AArch64 macOS 的 ReleaseSafe/ReleaseFast 运行通过 6/6 测试，最终指令审计通过。x86_64 Linux 与 AArch64 Linux 的交叉产物单独进行指令审计，执行状态保持 `not_run`。本机 IEEE/CRC-32C 执行的是各自基线；不能将它计作 PCLMUL/SSE4.2 硬件执行。

```sh
zig build test-workloads test-workloads-audit -Doptimize=ReleaseSafe -j1 --summary all
zig build test-workloads test-workloads-audit -Doptimize=ReleaseFast -j1 --summary all
zig build test-workloads-audit -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe -j1 --summary all
zig build test-workloads-audit -Dtarget=aarch64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe -j1 --summary all
```

指令审计需要安装 `tools/requirements-audit.txt`，可通过 `-Daudit-python` 指定 Python。

下一阶段仍需同契约的静态/对象/Plan、真实 Highway/Fearless 对照、冻结分布、交错采样、置信区间与校准。Vort 的 Huffman x2 宽化负证据继续保留在来源工程 `docs/performance/runtime-cpu-dispatch-pilot.md`；这里尚未复跑它，不能用历史吞吐替代新库的性能结果。
