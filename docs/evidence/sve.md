# Linux SVE 实际 lane 内核

本批推进设计 §5 的可伸缩专用对象，不改变 `Block(T, width).V` 的固定 lane 契约，也不完成完整设计目标。

`intrinsics.sve.countStarts` 在普通切片 ABI 内使用 WHILELO 创建当前有效谓词，LD1B 只读取有效字节，CMPNE 判定非 continuation 字节，两个 CNTP 分别累计匹配数和实际推进量。没有猜测的 256/512-bit 步长、补齐读取或标量尾部。库使用普通非 streaming SVE 上下文，不修改线程 VL。

`arm_sve` 候选只在 Linux AArch64 编入。Linux HWCAP_SVE（AT_HWCAP bit 22）和 PR_SVE_GET_VL 分别记录 ISA 与实际线程状态。VL 接受 16..256 字节的 16 字节倍数及 PR_SVE_VL_INHERIT；错误或无法确认状态时保守拒绝。LLVM 对 SVE 的解析后目标还包含独立 `fullfp16` 要求，准入同时核对两个 FP16 HWCAP 位，不从 SVE 推导所有特性。

`sve_vector_bytes` 是 Host 探测时的线程 VL 快照，纳入 seal 并通过 explain/writer 报告。SVE 切片内核以运行时谓词计数推进，因此原 Plan 的调用不依赖该快照；这不提供依赖固定 VL 的线程绑定计划或通用亲和性保证。Linux [SVE 文档](https://docs.kernel.org/arch/arm64/sve.html) 是 HWCAP 与线程状态接口参考。

本机为 macOS AArch64，使用原版 Zig 0.16.0。ReleaseSafe 与 ReleaseFast 各 21/21 构建/审计步骤通过，包含专用对象、最终产物基线隔离和三个编译负例（错误架构、缺少 SVE、非 LLVM 后端）。本机 25/25 dispatch 测试和生成 Plan 验证通过。反汇编包含 WHILELO、谓词 LD1B、CMPNE 和两个 CNTP；对同一真实对象移除 SVE 许可时，审计器正确拒绝指令低报。原始机器码审计与检查状态保存在 [sve/](sve/)。

`tests/sve/consumer.zig` 直接核对 startup HWCAP 和真实 PR_SVE_GET_VL；对 16 个起点偏移与长度 0..1025 的 16,416 组输入比较独立标量结果、available/required 候选及默认基线计划。保护页覆盖 0..2×VL 的尾部以及指向不可访问页的空切片，入口计数与 explain 对照实际计划。仅测试程序调用 PR_SVE_SET_VL，改变线程 VL 后复用原 Plan，逐次重新探测并检查新的尾部，最后恢复原 VL；库不调用该接口。

CI 使用同一个 baseline Linux 程序分别执行 QEMU 的 `max,sve-max-vq=1/2/4` 与 `cortex-a53`，要求真实报告 16/32/64 字节和无 SVE 回退。ReleaseSafe、ReleaseFast 两个独立任务归档程序、ISA JSON 与原始执行报告。本机没有 qemu-aarch64；目标执行由 Linux CI 的 QEMU 完成，交叉编译与实际执行分别记录。QEMU 只证明行为，不提供硬件吞吐证据。

[103298a 的初次 CI](https://github.com/passchaos/zev/actions/runs/50959228620) 在两个优化等级都通过编译与 ISA 检查，但首次 128-bit 执行报 `FalseVectorPermission`。该保护页程序链接 libc，startup auxv 由 libc 初始化，而 `std.os.linux.getauxval` 在原版 Zig 0.16 的该路径读取未初始化的内部 `elf_aux_maybe` 并返回零。验证程序改用 `std.c.getauxval` 独立读取真实 startup HWCAP；库的 `/proc/self/auxv` 探测与全部准入断言保留。原始失败及原因见 [ci_initial_failure.json](sve/ci_initial_failure.json)。

[5cab793 的专项 CI](https://github.com/passchaos/zev/actions/runs/50959938695) 两个优化等级的编译、ISA 检查、全部实际执行和归档均已通过。每个优化等级的四份报告都有同一实际 build_id、LLVM 后端与单次入口计数；每个配置各验证 16,416 组输入，共 131,328 组。以下值在两个优化等级一致，原始公开报告、步骤状态和归档摘要见 [ci.json](sve/ci.json)。这是两个独立 SVE 任务的成功，不表示该运行的完整 native 矩阵已通过。

| QEMU CPU | 实际 VL（字节） | 选中入口 | 保护页尾长数 | 原 Plan 下实际 VL 改变次数 |
|---|---|---|---|---|
| max,sve-max-vq=1 | 16 | arm_sve | 33 | 0 |
| max,sve-max-vq=2 | 32 | arm_sve | 65 | 2 |
| max,sve-max-vq=4 | 64 | arm_sve | 129 | 3 |
| cortex-a53 | 无 SVE | base | 33 | 0 |

候选没有 `prefer_from`，默认 planned 策略保留基线，未依据本批提升性能策略。SVE2、RVV、线程绑定计划与真实 SVE 硬件收益仍待后续实现和验证。

```sh
zig build sve-execution-artifact sve-execution-audit test-sve-negative -Doptimize=ReleaseSafe -Daudit-python=python3 -j1 --summary all
python3 tools/check_sve_execution.py --artifact zig-out/bin/zev-sve-execution --output zig-out/sve-evidence/execution.json
zig build test-sve-execution -Doptimize=ReleaseSafe -j1 --summary all
```
