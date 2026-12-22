# 发布归档的独立消费与撤销优化

设计 §8 要求外部 Zig 包直接使用库，并能在业务源码不变时撤销一个优化。此前独立消费验证使用相邻 checkout 的 `.path` 依赖；现在新增 [check_archive_package.py](../../tools/check_archive_package.py)，将归档通过 URL 与实际 Zig 包哈希导入临时消费项目。

全部过程使用原版 Zig 0.16.0。工具先创建独立项目构建根，再执行 `zig fetch`，核对源码位于该项目自己的 `zig-pkg/<hash>`。编译缓存也放在同一临时目录中；消费清单只包含 URL 和 hash，编译输出核对没有 Zev 工作区路径。项目清单、业务函数、helper 导入和两个独立命名空间均由消费方持有。

同一份 countStarts 业务源码分别按 native、baseline 与清空 candidates 构建。每个程序对 64 个元素偏移、0..129 全部长度执行 8,320 组独立标量参考，检查计划、direct、第二个命名空间、直接核心调用及真实入口计数。本机 AArch64 的 baseline 实际命中 arm_i8mm；清空候选后成为 direct/no_candidates。撤销前后业务源码摘要不变，三个部署配置有不同 build_id，重复 fetch 的包哈希稳定。

ab31760 的本地 Git 归档与 [公开 GitHub 归档](https://codeload.github.com/passchaos/zev/tar.gz/ab317604ba17ef26a69c425590bf1cb899dffbce) 分别完成 24,960 组实际输入验证。二者归档字节摘要不同，但经 Zig 核对的包内容哈希相同：`zev-0.1.0-8uUgx2dVFwEoT_YWWVYCNendS0rue0YkFrPKBEwzZ9IR`。完整命令、输出、归档摘要、实际选档和源码摘要见 [validation.json](archive_package/validation.json) 与 [public_archive.json](archive_package/public_archive.json)。

`zig build test-kernels-archive -j1 --summary all` 验收目标为 2/2 步骤通过，见 [gate.json](archive_package/gate.json)。它纳入三平台 CI 和 release-gate；本机测试的是 ab31760 已发布 Git 快照。f67b0a2 的 Linux、Windows、macOS 完整 CI 及三平台归档消费/撤销步骤均已通过，见 [ci.json](archive_package/ci.json)。该验证证明包路径、构建、语义、选档与可撤销性，不提供硬件吞吐成绩，也没有创建发行标签。
