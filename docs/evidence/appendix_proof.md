# 原版 Zig 多对象附录验收

[tools/proof/](../../tools/proof/) 包含 design.md 附录的三个原始文件。`check_proof_sources.py` 将每个文件与文档里的对应 Zig 代码块逐字比较，三项通过；没有依赖 Zev、外部库或修改后的编译器。

原版 Zig 0.16 在本机分别编译 baseline/native 两个名字不同的 C 入口，链接到一个 baseline 主程序。主程序对 64 个偏移 × 130 个长度逐一比对独立标量参考，共 8,320 组输入匹配两个对象。构建 9/9 步骤通过。

`-Dx86-link` 分支编译并链接 x86-64 Linux musl baseline/v3 对象，8/8 步骤通过。该分支只取得编译与链接证据，没有执行交叉产物，也不计为吞吐或硬件探测验证。本机分支直接调用 native 对象，只用于构建机上的私有验证，不能作为可移植发行程序。

证据、源码摘要和执行状态见 [appendix_proof.json](appendix_proof.json)。根项目新增 `test-proof` / `test-proof-cross`，先检查源码身份，再运行相应附录命令；CI 也加入这两个目标。

```sh
zig build --build-file tools/proof/build.zig -j1 --summary all
zig build --build-file tools/proof/build.zig -Dx86-link -j1 --summary all
zig build test-proof test-proof-cross -j1 --summary all
```

该验收证明原版 Zig 的多对象边界，不替代库的真实 CPU 准入、完整 ISA 隔离或性能校准。
