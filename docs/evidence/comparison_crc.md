# 两种 CRC 的同契约真实库对照

本批覆盖设计 §7.2 的 IEEE CRC-32 和 Castagnoli CRC-32C。每个实现接收上次返回的 CRC 与普通字节切片；0 表示开始，空输入返回 previous。两个多项式独立，不能互为回退。Zev 的 x86 IEEE PCLMUL 入口保留 `requires_len = 128`，CRC-32C SSE4.2 入口独立注册，默认均没有性能分界。

Highway `63b07a61fa8db942df81ef573bff4400c5442986` 的适配器使用真实 `CLMulLower/CLMulUpper`。它从 Highway CRC-64 示例的折叠方式与 Vort 的反射多项式折叠推导为 CRC-32，采用各自多项式生成的常数，在栈上完成 16 字节最终归约，再处理尾部；不将 CRC-64 输出当成 CRC-32 对照，也不以标量 shim 冒充 Highway。它是一种同契约实现，不代表 Highway 所有可能 CRC 实现的最佳成绩。Fearless CRC 适配器本批为 `not_run`，没有生成虚构对照行。

## 正确性和调用路径

每个独立进程在计时前验证 17,024 组输入：16 个偏移、0–129 和 511/512/513 的长度、混合字节与全 0xff、两个初始 CRC、两种多项式；每条路径同时验证整段和两段增量更新。标准检查值分别为 `cbf43926` / `e3069283`。独立 oracle 按位递推，不调用 std CRC 或 SIMD 内核。

11 条路径为 scalar/baseline inline、baseline/specialized object、三种 Plan 方法、native inline、Highway static/dynamic/native。x86 的对象地址来自真实 Plan 并按测试长度重新取址，短输入不能绕过 PCLMUL 安全下限。native 参考只在编译目标实际允许时调用 PCLMUL/SSE4.2。

AArch64 尚没有 Zev CRC 额外候选，auto 解析为 `direct / no_candidates`，Plan 为 0 字节。此时对象对照由同一基线内核体的独立 C 包装提供，specialized_object 是基线别名，三种 Plan 列也都使用 direct 路径。元数据记录 `mode`、`mode_reason` 和 `object_origin`；这些列之间的短输入计时差异是内联与编译布局差异，不能当成额外 ISA 或性能策略收益。单版本 direct 没有冷探测，解析耗时可以为 0；统计检查只对显式 direct 接受零耗时，runtime 仍要求正数。

## 采样与结果

Apple M5 Pro，原版 Zig 0.16。Zig 的 macOS AArch64 baseline/native 查询返回 apple_m1；CRC 的 Clang 静态版本显式用 apple-m1 匹配部署 CPU，native 版本另用构建机 native。完整特性、命令和编译器版本见 [environment.json](comparison_crc/environment.json)。

13 个长度 × 两种多项式 × 三个独立进程，共 78 份记录。每进程 22 轮，11 路径旋转并交替正反交错，共 18,876 个计时样本；每份分别报告中位数、p95 与 2,000 次配对 bootstrap 的 95% 区间。下表是三个进程中位数的中位数，单位 ns/call。

| 多项式与长度 | Zev native inline | Zev 基线 Plan（direct） | Highway static | Highway dynamic | Highway native |
|---|---:|---:|---:|---:|---:|
| IEEE 128 | 164.00 | 164.27 | 163.06 | 163.01 | 163.05 |
| IEEE 4096 | 7,136.57 | 7,101.85 | 452.15 | 453.86 | 453.12 |
| IEEE 1 MiB | 1,840,666.50 | 1,840,708.50 | 76,854.50 | 76,979.50 | 76,979.00 |
| IEEE 16 MiB | 29,511,146.00 | 29,525,854.00 | 1,232,146.00 | 1,229,583.50 | 1,233,833.50 |
| Castagnoli 128 | 163.64 | 163.96 | 151.35 | 151.74 | 151.42 |
| Castagnoli 4096 | 7,102.68 | 7,145.07 | 446.43 | 446.43 | 444.96 |
| Castagnoli 1 MiB | 1,841,500.00 | 1,842,562.00 | 76,916.00 | 76,978.50 | 76,875.00 |
| Castagnoli 16 MiB | 29,558,041.50 | 29,502,646.00 | 1,237,459.00 | 1,235,542.00 | 1,236,062.50 |

大输入上当前 Zev AArch64 的 std table 路径明显落后于 Highway PMULL 折叠，1 MiB 差距约 24 倍。原因包含内核算法和硬件原语，不能全部归因于分派抽象；本批说明 AArch64 carryless multiply / CRC 后端值得补齐。没有修改默认策略，也没有把 direct 别名之间的差异作为准入证据。

Highway baseline/native CRC 对象的反汇编均确认实际含 PMULL，摘要与指令样本见 [highway_isa.json](comparison_crc/highway_isa.json)。这证明原语实际发出，不代替外部库的完整符号隔离审计。

长度覆盖空输入、极短输入、16 和 128 边界、4 KiB、64 KiB、1 MiB、16 MiB。本机报告 L1D 64 KiB、L2 8 MiB，未报告 LLC 容量；16 MiB 标记为大工作集。输入仍是合成字节，冻结 Vort 实际调用分布、关键规模退化门槛和默认准入为 `not_run`。编译在串行正式采样前结束，没有暂停其他进程。

## 体积、审计和复算

比较程序 `.text` 为 371,556 字节；两个独立 Zev direct/auto 消费程序均为 237,988 字节，增量为 0，均实际运行，auto 在本机确认为 direct。两个消费程序的基线对象和最终 ISA 审计通过，见 [isa-direct.json](comparison_crc/isa-direct.json) / [isa-auto.json](comparison_crc/isa-auto.json)。host-only 比较程序包含 Highway 的多版本代码和 native 对象，没有取得可移植发行二进制的整体 ISA 审计结论。

比较程序 SHA-256：`333ef011c02be2958486fc0fe724f53d03aa571ad2a03a6cf2394eccecd48f53`。归档包括全部命令、构建耗时、源码摘要、对象摘要、[原始 gzip 样本](comparison_crc/samples.tar.gz) 与 [summary.json](comparison_crc/summary.json)。源码和 78 份原始记录重新核对通过；检查同时验证两种多项式、声明的全部长度和独立进程矩阵、完整采样顺序、返回值、增量验证声明、同一 build_id 与未提升默认的决定。

```sh
python3 tools/benchmark_crc.py --highway /path/to/highway \
  --output /tmp/zev-crc --rounds 22 --processes 3 \
  --audit-python /path/to/python-with-instruction-decoder
python3 tools/check_crc_evidence.py
python3 tools/check_crc_evidence.py --check-sources # 仅要求当前源码仍与该次采样一致时使用
```

Linux 的 PCLMUL/SSE4.2 真实执行由 [9f0fb77 CI](ci_9f0fb77_status.json) 的 workload 步骤验证，不是本机 CRC 性能成绩。Windows/macOS 全任务通过，Linux 仍需解决 QEMU 安装并完成后续执行；整体设计保持未完成。
