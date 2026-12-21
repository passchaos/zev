# 静态库多实例与 Linux CPU 解析

本批覆盖设计 §4.3/§7.1 的静态库重复嵌入、独立实例命名和最终产物审计，并修复实际 CI 中的 Linux 探测停滞。

## 静态库

两个独立静态库分别使用相同内核组名和不同 namespace，包含自己的 runtime 计划、基线与额外对象。消费程序通过两个 C 入口调用它们，逐一与标量参考比较 8320 组偏移/长度输入，并验证两个 build_id 不同。

- AArch64 macOS：Debug、ReleaseSafe、ReleaseFast 均真实运行通过。
- AArch64 macOS：ReleaseSafe/ReleaseFast 多组最终产物审计通过。
- x86_64 Linux：ReleaseSafe 两个静态库及最终程序交叉链接和指令审计通过；not_run。
- 复用同一个 namespace 时，链接明确拒绝重复的 zev_build_id/zev_panic 符号。

`auditKernelGroups(b, exe, modules)` 逐组核对身份、基线对象、额外对象与 ABI 入口。报告保留各组 build_id，并对同一最终可执行文件给出聚合身份和最终文件摘要。单组 `auditKernels` 使用同一审计流程。

## Linux 解析修复

旧版 x86 探测使用 `takeDelimiterExclusive` 读取 `/proc/cpuinfo`，该接口只消费行内容，不消费换行符；下一次读取同一换行符返回空切片，导致循环停滞。GitHub 的 02cd0bf Linux 任务在该步骤持续运行。

现改为 `takeDelimiter`，消费完整行与分隔符，正确处理空行和没有末尾换行的数据。独立解析器测试验证两份 CPU 记录取共同特性，以及无记录和格式错误的处理。`test-dispatch` ReleaseSafe 9/9 通过。

旧 CI 取消请求因缺少 API 认证返回 401，未成功取消。新工作流已增加 job/关键步骤超时。修复后的 Linux 真机执行仍需新流水线提供证据，不能将本机解析器测试计为 Linux 执行。

## 复现

```sh
zig build test-dispatch test-kernels-static -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels-static -Doptimize=Debug -j1 --summary all
zig build test-kernels-static test-kernels-static-audit -Doptimize=ReleaseFast -j1 --summary all
zig build test-kernels-static-negative -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels-static-audit -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe -j1 --summary all
```

裁剪、完整 LTO/优化矩阵、更多平台的实际执行和性能校准仍未完成。
