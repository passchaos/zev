# Windows 参数与 ELF 符号伴随审计修正

公开 [CI run 50874451030](https://github.com/passchaos/zev/actions/runs/50874451030) 对应 `36f57d7`。观察时总状态仍为 queued，三项平台任务已有两项结束；不能据此声称全部平台通过。原始公开错误保留在 [ci_platform_annotations.json](ci_platform_annotations.json)。

Windows 已通过静态库步骤，但 release-tag smoke 报 `no step named '.1.0'`。实际命令显示 `-Drelease-tag=v0 .1.0`，错误发生在 shell 参数传递，尚未执行 tag 检查程序。工作流现在给包含小数点的 `-Drelease-tag=v0.1.0` 加引号；signed-tag smoke 同样显式引用参数。Windows 修正后的实际执行仍待新流水线确认。

Linux 已执行裁剪后的静态消费程序，随后符号伴随审计报 `runtime layout mismatch`。ELF 解析器保存的文件类型 `e_type` 被遍历节表时的 `sh_type` 覆盖，最终身份错误地包含最后一节的类型。裁剪工具删除调试/符号节会改变最后一节，从而拒绝运行布局一致的程序。修正使用独立 `elf_kind` 保存文件类型，运行段、地址、权限、实际字节和所有 SHF_ALLOC 节仍逐项核对。

新增回归覆盖非分配节的重新排序，以及真正改变 ELF 文件类型必须拒绝。原有代码、数据、执行段填充、入口、地址和 Mach-O 导出变更负例继续保留。

本机验证：符号伴随 19 项测试和性能统计 8 项测试通过，quoted release-tag 与 signed-tag diagnose 检查通过。x86-64 Linux musl 消费程序交叉链接成功；本机没有可用的 ELF strip 工具，原版 Zig 0.16 的 objcopy 对这次 `--strip-all` 报 `unimplemented`，因此本次未完成实际 ELF 裁剪审计。该失败不计为 Linux 执行或审计通过。修正后的远端平台结果继续单独记录。

## GNU strip 的后续复现与严格修正

50888b2 的公开 run 50876529048 仍报告 Linux 裁剪布局不匹配，同时真实负载的 PCLMUL、SSE4.2 和 x86_v3 入口已执行。文件类型修正消除了一个解析错误，但不是这项 CI 失败的全部原因。

后续在本机找到 WebRTC 工具链的 LLVM strip，并取得 SHA-256 核对通过的 GNU binutils 2.47 / zstd 1.6.0 macOS 工具包。对同一个原版 Zig 0.16 生成的 x86-64 Linux ELF：LLVM strip 保留布局；GNU strip 把 PT_TLS 的文件偏移从 1,353,888 移到 1,411,376。该 TLS 段 `p_filesz=0`，仅包含零初始化内存，文件偏移没有加载语义；地址、内存大小、对齐和权限均未改变。

审计现在只对 `PT_TLS && p_filesz == 0` 归一化 p_offset，包含已解析头及 PT_LOAD/PT_PHDR 内映射的同一头字段。非零初始化 TLS 的文件偏移，以及零初始化 TLS 的地址、大小、对齐和权限改变仍拒绝；普通执行段填充、代码和数据保持严格核对。错误报告另给出首个段字段或字节偏移，便于定位后续真实差异。

23 项伴随测试通过。GNU 和 LLVM 裁剪产物得到相同的加载身份及运行节摘要；完整 GNU 裁剪静态库 ISA 审计 28/28 步骤通过，核对两个独立内核组及两个受守卫的 XGETBV 边界，见 [gnu_strip_tls_audit.json](gnu_strip_tls_audit.json)。这是本机交叉链接和审计证据，不计 Linux 硬件执行，也不预判修正后的远端 CI 结果。

## 9f0fb77 的远端推进

公开 [run 50879565481](https://github.com/passchaos/zev/actions/runs/50879565481) 的 Linux 任务已推进到 `Install QEMU user-mode`，此步骤 apt 返回 100。前面的串行步骤已完成，包括无 LTO/full/thin LTO 的裁剪审计和 Wasm 执行；GNU TLS 修正不再停在原来的布局错误。精确 apt stderr 未公开，不能把退出码单独当成包缺失的证据，见 [ci_qemu_installation.json](ci_qemu_installation.json)。

工作流改为安装标准 `qemu-user`，使用 `qemu-aarch64`/`qemu-riscv64` 运行同一批 musl 产物，并通过 report_ci.py 捕获 update/install 的公开错误。此修改避免依赖带 static 后缀的包和命令；修正后的 QEMU 安装与目标执行仍需远端确认。
