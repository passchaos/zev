# 完整导入图的目标与优化隔离

在构建真实库对照时发现：旧 `Graph.clone` 只检查被复用模块自身的 target/optimize。父模块匹配基线，但子依赖保留 native 或其他优化配置时，会直接复用这个不完整匹配的图。这违反设计 §4.3 的“同档导入图”约束，并使基线测量的编译配置缺少证明。

现在只有整个传递依赖图的 CPU/OS/ABI/对象格式及优化配置都匹配，才允许复用。检查用 visited 集合处理环；任一节点不匹配时，重新构造图并通过既有 copies 映射保持共享模块身份。

`fixture_graph.zig` 故意构造一个目标匹配的父模块，其子依赖使用额外 ISA 和不同优化等级。叶模块报告真实 `builtin.cpu.features`/`builtin.mode`，父模块在编译期要求它们与自身一致。

- `test-kernels-import-graph-negative` 直接导入错误图，要求编译器拒绝。
- `test-kernels` 经 addKernels 构造 direct/runtime 图后编译并运行通过。
- `test-kernels-static` 两份独立静态库均通过 8320 组输入。

本批修正后重新构建性能产物。修正前的小规模运行只用于确认对照内核语义，不纳入性能证据。

```sh
zig build test-kernels-import-graph-negative test-kernels test-kernels-static -Doptimize=ReleaseSafe -j1 --summary all
```
