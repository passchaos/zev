# 其他 OS 的 direct 构建边界

设计 §5.2 要求其他目标先支持 direct 和单 lane 语义，线程 scope 仍只在已验证的 64-bit Linux/macOS/Windows 范围开放。原构建器对 x86-64/AArch64 无条件注册线程测试，导致 `zig build --help -Dtarget=x86_64-freebsd` 在构造图时因不支持 thread scope 而 panic，普通 direct 消费也被阻断。

线程测试注册现先核对 OS，再按原有 64-bit 架构注册。这不改变其他 OS 的 runtime 准入，也不改变已支持平台的线程测试。FreeBSD 的完整构建图已成功，原有 `test-kernels-compile -Dtarget=x86_64-freebsd -Dcpu=baseline -Doptimize=ReleaseSafe` 的 18/18 步编译与链接通过，纳入 Linux CI 的跨目标链接步骤。

额外执行原有 `test-kernels-audit`，没有把编译成功当成 ISA 已通过。两个 final direct 程序都在严格 baseline 下被拒绝：标准库 Thread.spawn 和 C allocator 的 TZCNT 被识别为需要未声明的 BMI。19/22 步成功、两个最终审计失败，原始拒绝、manifest 与实际 ELF 摘要保存于 [direct_other_os/](direct_other_os/)。manifest 的 OS 为 freebsd，两个组都没有额外 runtime component。

因此当前证据为：构建图、内核编译与链接 passed；目标执行 not_run；这两个默认消费程序的严格 baseline 最终 ISA rejected；硬件性能 not_measured。未提高 baseline、未豁免相关标准库函数，也未修改编译器。后续应分别验证明确的消费后端/部署配置，不能把当前配置列为已认证的通用 FreeBSD 发行程序。

完整记录见 [validation.json](direct_other_os/validation.json)。
