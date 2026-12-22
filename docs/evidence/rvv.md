# RVV 原语与线程状态基础

本批实现设计 §5/§8 的 RVV 原语和状态基础，不把它作为已完成的通用 runtime 后端。`Block(T, width).V` 继续保持编译期固定 lane。

`intrinsics.rvv.countStarts` 使用 VSETVLI 返回的实际 VL，而不是 VLENB 或猜测的 128/256/512-bit 步长。VLE8.V、VAND.VX、VMSNE.VX 和 VCPOP.M 在当前有效元素上统计 UTF-8 非 continuation 字节；空输入不加载地址。`vectorBytes` 只读取硬件 VLENB。两个接口要求 RISC-V 64+v 和原版 LLVM，采用普通标量 ABI；调用线程必须具有真实执行许可。库不调用 PR_RISCV_V_SET_CONTROL。

Linux [RVV 文档](https://docs.kernel.org/arch/riscv/vector.html) 与 Linux UAPI 的 PR_RISCV_V_GET_CONTROL=70 是线程控制参考。当前状态、下一次 exec 的状态和继承位分别解码；保留/非法编码拒绝，当前 default 为 unknown，next/inherit 不授予当前许可。内核源码确认 current ON 无法再被该线程关闭，默认状态在 exec 时决定；这不提供自动跨线程绑定保证。

`dispatch/rvv_state.zig` 分别记录 ELF 初始 HWCAP、独立 HWPROBE 与当前线程控制；各探测失败独立保留。Linux 的 `riscv_get_elf_hwcap` 在线程 V 未获许可时屏蔽 ELF V 位，而 ELF auxv 是启动快照。因此缺少 ELF 位不能断言当前硬件没有 V，也不能在外部开启线程许可后继续把旧 ELF 状态当作当前许可。

`rvv_hwprobe.zig` 使用 [HWPROBE](https://docs.kernel.org/arch/riscv/hwprobe.html) 的 IMA_EXT_0 key=4、V bit=2；空 CPU 集合请求所有在线 CPU 的共同能力。已知 HWPROBE 结果优先，查询未知时只有独立确认的正向 ELF V 位可证明 ISA，负向/未知 ELF 位保留 ISA unknown。当前许可只来自有效的 prctl current 字段。未知 key、失败 syscall、非法状态与 next/inherit 都不授予执行许可。

观察值不返回 sealed Host 或机器码地址，也不能用于现有 resolveWith。ARM 与 RVV 复用严格的 ELF64 little-endian auxv 读取/解码，既有 ARM 的完整/部分能力语义和失败来源保留。

本机使用原版 Zig 0.16.0。ReleaseSafe、ReleaseFast 各 13/13 步骤通过，包含独立对象、全部对象指令、实际基线低报拒绝、三个编译负例及 baseline Linux 状态程序。28/28 dispatch 测试验证 27 种 current/next/inherit 组合、保留编码、未知硬件 key、负向 ELF 快照与不支持的平台；六项 RVV 审计检查防止 CSR、向量操作和压缩指令被隐藏，既有 15 项边界与 12 项 ISA 测试通过。共享读取后的 RVV/SVE 编译、真实 dispatch 与最终 SVE ISA 回归共 33/33 步骤通过。

Apple Command Line Tools 的 llvm-objdump 缺少 RISC-V target。本机采用已安装 Rust LLVM 的完整 objdump 解码实际字节，再用原版 Zig 的 LLVM cc1as 按解析后的目标特性验证；没有修改或安装编译器。两个对象的审计、摘要与原始反汇编保存在 [rvv/](rvv/)。审计显式检查 RVV 算术/访存编码与 VL/VTYPE/VLENB 等 CSR，baseline 不能靠把指令文本改成 ret 来获得通过。

`tests/rvv/state.zig` 是 baseline Linux 程序，独立对照 libc startup HWCAP、原生 HWPROBE 与当前 prctl 返回值。CI 分别在配置 VLEN 128/256/512 和无 V 的 CPU 中运行它，并保留 unknown/拒绝结果。**状态程序不执行 RVV 指令**：该检查不是实际 RVV 内核差分、保护页或最终 ISA 证书。本机没有 qemu-riscv64。

[56322c4 专项 CI](https://github.com/passchaos/zev/actions/runs/50967676403) 的 ReleaseSafe/ReleaseFast 两个基础任务均成功，八份真实状态报告的 HWPROBE 正确区分有 V 与无 V。prctl 全部返回 EINVAL，permission 保持 unknown，没有被硬件位、next 或 inherit 授权。独立对象审计、编译负例与归档也通过；公开矩阵状态和原始报告见 [ci.json](rvv/ci.json)。共享 auxv 读取后的 SVE 两个任务同样通过，见 [rvv_shared_auxv_ci.json](sve/rvv_shared_auxv_ci.json)。该运行的完整 native 矩阵仍在执行，不计为全平台通过。

已检查 QEMU 9.2 的 linux-user RISC-V target_prctl.h，它没有 RVV 专用控制支持；无法查询时必须保持 unknown，不据 HWCAP 强行把观察改成当前许可。后续完整 Linux guest 或硬件执行需验证正向许可、RVV 多 VL 结果和线程作用域。当前证据仍缺：RVV 实际内核执行、最终产物隔离、线程绑定 Plan、真实部署收益。默认 RISC-V auto 继续使用 direct，不开放未经验证的 process runtime 候选。

为下一步完整 Linux guest 取得固定的 Alpine 3.23.3 RISC-V 镜像，官方 ISO SHA-256 已核对；提取 Linux 6.18.7-0-lts 内核和配置再次校验。配置启用 RVV、默认用户态向量许可、initrd、proc 和串口控制台。`tools/prepare_rvv_kernel.py` 可从镜像准备约 22 MiB 的原始 Image，不重编译内核或工具链；本机流程通过，摘要见 [guest_kernel.json](rvv/guest_kernel.json)。当前只完成准备，guest boot 与 RVV 执行仍为未验证。

完整 guest 的差分程序、独立 RVV 入口计数、确定性 initramfs 和系统 QEMU CI 已接入；两个优化等级编译及原语对象审计通过。2d896d7 两个完整 Linux guest 任务的正向许可、boot、实际 VLEN、RVV 结果、保护页和 exec/off/on 转换共 131,328 输入通过，见 [rvv_guest.md](rvv_guest.md)。最终 RISC-V ISA 隔离与生成 runtime/ThreadHost 接入仍未完成。

```sh
zig build rvv-intrinsics-artifact rvv-intrinsics-audit test-rvv-negative rvv-state-artifact -Doptimize=ReleaseSafe -Drvv-objdump=llvm-objdump -j1 --summary all
python3 tools/check_rvv_state_execution.py --artifact zig-out/bin/zev-rvv-state --output zig-out/rvv-evidence/state.json
```
