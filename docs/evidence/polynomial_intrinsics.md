# 多项式乘法与硬件 CRC 原语

本批按设计 §3/§5/§7 的真实调用方证据，补齐 AArch64 多项式乘法及两种架构的 CRC 原语。原语检查编译对象的 arch/feature；runtime 部署由真实 Host 和具名 Plan 另外准入。普通 Zig 内核及切片 C ABI 保持原样。

## 标量语义和后端成本

| API | 精确语义 | 编译需求与成本 | 实际调用方 |
|---|---|---|---|
| aarch64.carrylessMul(a,b,a_lane,b_lane) | 选择两个 u64 lane，返回完整 128 位 GF(2) 乘积 | aes；00 用 PMULL，11 用 PMULL2，混合选择另需 lane 重排 | IEEE/Castagnoli 四路多项式折叠 |
| aarch64.crc32CWord(acc,word) | 对 raw CRC-32C 累加器处理 word 的 8 个小端字节 | crc；CRC32CX，原版 Zig 的 32 位累加器显式绑定 w0 | CRC-32C 短输入与字处理 |
| aarch64.crc32Byte(acc,byte) | raw IEEE CRC-32 单字节更新 | crc；CRC32B，w0/w1 绑定及必要寄存器传送 | IEEE 折叠尾部 |
| aarch64.crc32CByte(acc,byte) | raw CRC-32C 单字节更新 | crc；CRC32CB，同样显式绑定 | CRC-32C 短尾与折叠尾部 |
| x86.crc32CWord(acc,word) | 同一 CRC-32C 八字节语义 | sse4_2；CRC32Q，返回低 32 位 | CRC-32C SSE4.2 内核 |
| x86.crc32CByte(acc,byte) | 同一 CRC-32C 单字节语义 | sse4_2；CRC32B | SSE4.2 短尾及允许该指令的折叠尾部 |

CRC 原语不做 initial/final complement；调用方按 `~previous` 开始，最后返回 `~state`。IEEE 与 Castagnoli 的多项式始终独立，不互为回退。`carrylessMul` 与普通整数乘法不同，逐位异或乘积不进位。

## 真实对象和能力准入

新增 `arm_pmull`、`arm_crc32` 档位。LLVM 的 aes 特性包含 AES 与 PMULL，macOS 分别读取 FEAT_AES/FEAT_PMULL 并结合三态事实，Linux HWCAP 必须同时具有 AES/PMULL 两位；仅有一位不能授权。CRC 独立读取 FEAT_CRC32 / HWCAP CRC32 位，不从 AES 推导。已知缺失证明不可用，unknown 不能证明可用。

本机三个 sysctl 分别返回 1。测试覆盖全部 9 种 yes/no/unknown 组合，以及 Linux 的 AES-only、PMULL-only、两位齐全、CRC-only；真实可执行 Plan 仍只接受 sealed Host。12/12 dispatch 测试通过。

IEEE 的 PCLMUL/PMULL 安全下限均为 128。Castagnoli 增加独立的 PCLMUL/PMULL 长输入入口，并保留 SSE4.2/ARM CRC 字处理作为短输入候选。所有候选没有 prefer_from，planned 默认仍走基线。强选多项式入口在 128 以下也回到基线；CPU 不允许或未编入的档位不能被强选。

折叠常数按各自反射多项式在 comptime 生成，包括 x 的幂和 Barrett 常数；IEEE 的 mu 为 `1f7011641`，Castagnoli 为 `dea713f1`。常数生成没有进入热循环。数据继续跨 4 个 128 位累加器折叠，尾部只读取剩余字节；对象目标允许时使用硬件字节更新，其他目标保持位递推。

## 验证

原版 Zig 0.16，本机新原语测试 3/3 通过：四种 lane 选择及高位模式、CRC-32C 字处理、多种初值下全部 256 个字节的 IEEE/CRC-32C 更新。既有 sum/dot 测试也通过，x86 PCLMUL 测试在 AArch64 上明确 skipped。

真实 workload 的 6/6 语义测试和保护页测试通过，包含每个偏移/尾长、增量更新、128 字节安全边界、强选与拒绝。实际路径命中 arm_pmull/arm_crc32，并与各自独立参考输出相同。AArch64 macOS 最终对象/程序 ISA 审计通过，见 [native audit](polynomial_native_macos_audit.json)；AArch64 Linux musl 交叉链接及 ISA 审计通过，见 [cross audit](polynomial_cross_aarch64_linux_audit.json)，执行为 not_run。

x86-64 的多项式/CRC 原语和 workload 全部交叉编译通过；9 个特性拒绝对象通过，包含在 PCLMUL 对象内拒绝 CRC 字/字节，以及在 AES 对象内拒绝 CRC 字/字节。新 x86 CRC 原语实际执行仍需后续 native CI 确认，交叉编译不替代执行。

x86-64 Linux musl 的最终对象/程序 ISA 审计另通过 19/19 步骤，见 [x86 cross audit](polynomial_cross_x86_linux_audit.json)，覆盖 PCLMUL、SSE4.2、基线与受守卫的 XGETBV 边界；此记录仍是交叉审计，不计实际执行。

后续 c4deb31 的公开 CI 定位到原版 Zig 自托管 Debug x86 后端不支持 `q` 约束。改为普通寄存器后，`crc32b` 的通用后缀处理又将累加器错误改成 AL。现显式绑定 eax/cl 并使用无后缀 `crc32`，保留目的 32 位、输入 8 位；Debug x86 交叉编译通过。具体错误和修正见 [ci_crc_debug_constraint.json](ci_crc_debug_constraint.json)，没有修改编译器或用标量替换硬件原语。

原语测试与负例统一拆到 src/build/intrinsics_tests.zig，原有命令保持可用，避免继续扩大顶层构建文件。

## 性能证据与剩余工作

[c81b0c8 的 table 对照](comparison_crc.md) 保留了原始差距。中间仅 IEEE PMULL / CRC-32C 字处理的 [18 份记录](comparison_crc_arm/summary.json) 保留为诊断；该工作树随后被通用折叠和硬件尾部替代，源文件摘要及不可变程序摘要仍在，不将其当成当前发布或默认准入证据。

最终两种多项式的 [comparison_crc_arm_final/](comparison_crc_arm_final/) 使用真实 Highway、11 路径、7 个长度和三个独立进程，包含短输入、128 安全边界两侧及大输入。完整结果单独复算，不与中间版本混为同一次测量。冻结 Vort 实际调用分布、完整默认准入仍为 not_run，未提升任何默认性能 case。

本机最终 42 份记录，每份先通过 17,024 组两种多项式、初值、偏移、尾长和增量更新检查。各进程 22 轮，总计 10,164 个交错样本。下表为三个进程中位数的中位数，单位 ns/call；配对 95% 区间保留在原始 summary 中。

| 多项式与长度 | 基线 Plan | available Plan | native inline | Highway native |
|---|---:|---:|---:|---:|
| IEEE 128 | 163.160 | 3.231 | 2.760 | 160.846 |
| IEEE 129 | 165.099 | 3.309 | 2.824 | 166.098 |
| IEEE 4096 | 7,102.679 | 101.214 | 99.714 | 452.393 |
| IEEE 1 MiB | 1,837,083.500 | 21,375.000 | 21,624.500 | 76,771.000 |
| Castagnoli 7 | 2.451 | 2.531 | 1.635 | 16.670 |
| Castagnoli 128 | 163.370 | 3.273 | 2.755 | 149.737 |
| Castagnoli 129 | 165.393 | 3.357 | 2.824 | 153.977 |
| Castagnoli 4096 | 7,101.852 | 99.714 | 98.946 | 441.232 |
| Castagnoli 1 MiB | 1,837,459.000 | 21,292.000 | 21,396.000 | 76,854.000 |

1 MiB 上 available Plan 相对基线约 86 倍，相对这份真实 Highway 实现约 3.6 倍。但 Castagnoli 的 7 字节样本在各进程配对结果中持续退化，128 字节附近的 Plan 也落后于允许内联的 native 参考。正确性和长输入收益不满足完整默认准入：保留基线，继续冻结实际调用分布与关键规模复验。

比较程序 `.text` 为 400,304 字节；独立 direct/auto 消费程序分别为 237,988 / 264,704 字节，增量 26,716 字节；auto 在本机实际为 runtime，Plan 为 344 字节。两个消费程序真实执行并完成独立 ISA 审计，原始报告随该目录归档。比较程序 SHA-256 为 `cedd5f99695b867a782638c52d3005457b9ffb621d15e4c2c025f452323e25e1`。

c81b0c8 与 c38c6b1 的三平台 CI 已成功，包含 Linux 的 QEMU 执行，见 [ci_qemu_success.json](ci_qemu_success.json)。这证明前序平台修正，不替代本批新增原语的后续 CI。

```sh
zig build test-intrinsics -Dcpu=native -Doptimize=ReleaseSafe -j1
zig build test-intrinsics-negative -Doptimize=ReleaseSafe -j1
zig build test-workloads test-workloads-memory test-workloads-audit -Doptimize=ReleaseSafe -j1
python3 tools/check_crc_evidence.py docs/evidence/comparison_crc_arm_final
```

完整设计仍需 Huffman 单版本负对照、冻结负载、更多平台和线程向量状态验证，不能据本批原语/负载通过宣称目标完成。
