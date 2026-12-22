# 同提交发布证据门禁

CI 汇总六个目标任务组的 19 个配置。每个配置在完成相应构建、执行和指令检查后，在实际执行的 runner 上核对文件，再上传一份包含报告和摘要的 JSON。执行和 ISA 报告按最终二进制的 SHA-256 关联。分派测试还核对日志中的 Plan 构建 ID 已出现在同一产物的最终 ISA 报告中。完整 guest 报告额外核对 `/init`、initramfs 和全部预定启动配置。矩阵任务使用干净的本地 Zig 缓存，避免复用其他工作流留下的执行报告。

`release-source` 从工作流提交生成一份 `zev.tar.gz`。Linux、macOS 和 Windows 各自通过原版 Zig 从同一份归档构建独立消费程序，检查 native、baseline 和撤销优化三个实际执行结果。汇总重新比对归档中的 tar 与提交树，并要求三份收据的归档 SHA-256、文件大小、Zig 包哈希和业务源码摘要一致。[候选包验证](release_source_candidate.md)

macOS 原生和两档线程验证在同一个托管任务内完成，一个工作流只需取得一次 macOS ARM64 runner。原生配置以及两个线程优化等级分别上传收据。线程行动通过各自的安装目录读取二进制和执行报告，再用二进制摘要关联同一构建缓存里的最终 ISA 报告。[macOS 本机验证](macos_ci_runner.md)

| 配置 | 数量 | 必需证据 |
|---|---:|---|
| Linux x86-64、macOS AArch64、Windows x86-64 | 3 | 原生语义、ABI、工作负载与独立归档消费步骤通过。ReleaseSafe 的 direct 和 baseline 消费产物均实际执行。Linux/macOS 的对象与最终程序 ISA、热路径和裁剪步骤通过，Linux 还需 ELF full/thin LTO、Wasm scalar/SIMD 及受限环境执行，macOS 还需 NEON 结构指令检查。 |
| 原生线程 Plan | 8 | 两个优化等级，各四个平台。真实线程归属和错误线程零入口；适用平台额外验证 fork、迁移、最终 ISA，Linux x86-64 验证亲和性。macOS 的迁移范围为 driver，Linux 为实际探测 I/O。 |
| SVE | 2 | 同一消费产物的最终 ISA 审计，实际 128/256/512-bit VL 与无 SVE 的结果。 |
| RVV 原语与状态 | 2 | RVV 对象审计和低报拒绝，Linux 用户态模拟器的 HWCAP/许可状态执行。 |
| RVV 完整 Linux guest | 2 | 每个优化等级验证未裁剪基准、无 LTO 裁剪、Full LTO 裁剪、Thin LTO 裁剪四份最终产物。全部在三种 VLEN 与无 V 下执行。门禁核对它们使用同一组独立编译的内核对象。迁移用例在有 V 和无 V 下执行。 |
| x86 完整 Linux guest | 2 | 同一客体 ELF 的最终 ISA，CPU 上下线及三种 ISA 配置，包括同一个 guest 的异构 CPUID。 |

`release-evidence` 只下载当前 GitHub Actions 运行中的报告。它拒绝失败的依赖任务、缺失或多余的配置、非成功的必需步骤、其他提交或运行、错误的架构或优化等级，以及不相符的报告和摘要。重跑失败任务时，可保留同一个工作流运行中已经通过的早期 attempt。每项汇总保留原报告文件的 SHA-256，以便与该任务的归档核对。

标签与手动运行依赖 `release-evidence`。最终任务下载同一轮的归档和汇总，重新核对提交、运行 ID、19 项收据以及候选包 SHA-256，之后分别执行 `publish-gate` 与 `release-gate`。标签须指向被验证的提交并通过签名校验。Windows 收据覆盖 direct 构建和原生执行，PE ISA 审计仍未开放。SVE/RVV/热插拔的 guest 证据验证行为和指令，性能仍需实际硬件和冻结业务分布。

`python3 tools/test_release_evidence.py` 覆盖其他提交或工作流、检查跳过、缺行、额外配置、错误 ELF 和优化等级、缺失 guest 运行、错误的 LTO 档位或伴随文件，以及 Wasm SIMD 模块未被拒绝等负例。其中 x86 guest 和 Wasm 回归使用真实归档作为通过样本。

`1128d38` 的首轮矩阵中，macOS 原生任务因未取得托管 runner 而取消。汇总任务运行了验证器测试和同运行产物下载，随后在 `Verify same-commit execution and ISA evidence` 步骤报告 `required matrix jobs did not succeed: test`。通过报告上传步骤被跳过。这次运行验证了拒绝路径，19 项完整矩阵仍需成功执行。[macOS 任务](https://github.com/passchaos/zev/actions/runs/51026649420/job/157539877559) · [汇总任务](https://github.com/passchaos/zev/actions/runs/51026649420/job/157554922252)

`c8cdb8d` 的同提交工作流成功，公开归档中包含 **19 份配置收据**和 `verified-release-evidence`。合并后的 macOS 原生任务成功，归档分别包含原生、ReleaseSafe 线程和 ReleaseFast 线程收据。记录来自 GitHub 的公开任务结论与 ZIP 摘要。该次推送工作流跳过仅用于标签或手动运行的 benchmark gate。[成功汇总任务](https://github.com/passchaos/zev/actions/runs/51045354939/job/157614428540) · [公开归档摘要](release_evidence/c8cdb8d_ci.json)
