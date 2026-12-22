# 发布 Plan 的机器码调用路径

设计 §6 要求 direct 去掉探测、表和间接调用，无长度条件的 runtime 入口只使用预解析函数指针，有长度条件的入口使用编译期已知候选数的分支树。源码已实现该结构，但此前没有覆盖最终产物的专门证据。

新增 [hotpath/consumer.zig](../../tests/hotpath/consumer.zig) 和无计数器内核，分别导出 direct、函数指针和长度路由三种调用。初始化使用真实 Host；本机每个优化等级执行 558 次调用，覆盖安全/性能边界两侧。叶内核只进行固定整数运算，方便独立检查分派器的成本，性能分界是测试值。

[check_hotpath.py](../../tools/check_hotpath.py) 从实际 ELF/Mach-O 读取目标编译的 Plan 布局，按机器控制流跟踪寄存器、条件选择、栈槽和有限整数索引。每条 runtime 返回路径必须恰好执行一次由 Plan 函数槽加载的间接调用/尾跳；direct 只能到达静态纯助手。循环、未知控制流、错误指针来源、隐藏直接调用、探测指令、原子操作和非栈写入均被拒绝。LLVM 将部分二分选择折叠为条件选择和数组寻址，验证同时覆盖这两种形式。

11 项正负例通过，包含未知字段、常量代码指针、重复入口调用、循环、隐藏助手、探测、原子操作、ARM 指针以及合法的无环后向边。原有 ISA 审计的 Python 解码接口修正为实际 displacement 属性，并增加真实 CPUID 位经栈保存/恢复与身份数据精确匹配的正负例，12/12 项通过。

本机 AArch64 ReleaseSafe/ReleaseFast、x86 LLVM/自托管 ReleaseSafe 和 AArch64 Linux 的最终 CFG 与完整对象/最终 ISA 审计通过。native 两个优化等级实际调用通过；x86 与 Linux ARM 本机仅编译和审计，实际目标执行待 CI。报告与产物 SHA-256 已逐一核对，见 [validation.json](hotpath/validation.json) 以及各 `*-cfg.json`、`*-isa.json`。两个 32 位 Wasm ABI 模块各 3/3 实际执行通过；本机内核/静态库及独立包、源码依赖身份变化、性能分界缓存复用与所有构建负例也通过。

审计暴露未被读取的组身份在自托管链接结果中缺失。身份现在由独立数据对象导出，公开 build_id 直接引用导出的 64 字节，审计再核对该符号地址处的实际数据；不再用符号名子串加任意位置的字节出现作为证据。数据对象与代码对象有独立名称，改变性能分界会更新计划身份数据并继续复用内核代码。审计构建使用强链接引用；原版自托管链接器仅靠强制未定义名仍不能保留完全未被消费的数据，本次完整验证的消费程序在冷路径读取各组身份，不据此宣称所有未引用数据配置均已支持。

`test-hotpath` 与 `test-hotpath-audit` 纳入支持目标的 release-gate、Linux/macOS CI，并分别执行 x86 LLVM/自托管与 Linux AArch64 QEMU。3da7d18 的 Linux/macOS 完整任务及所有支持的热路径步骤已实际执行通过，见 [ci.json](hotpath/ci.json)。Windows 静态嵌入的所有权回归另见 [static_ownership.md](static_ownership.md)，已在本机修正和验证。未支持的目标显式报错；该验证不计为吞吐成绩，不修改编译器，也不认证原版 x86 Debug 的已知严格基线违规。
