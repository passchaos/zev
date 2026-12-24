# qword 五槽基准：冻结源码、构建与实际对象门禁

**本项只发布已完成的 build/check/codegen 证据，不含性能测量。** 固定候选的正确性归档见 [validation.md](validation.md)。不修改生产算法或初筛矩阵。

## 已完成的门禁

- 初始源码在执行前冻结；没有 postfix 修复。Python 普通和 `-O` 各 **66/66** 测试通过，三个预声明 CLI negatives 各 exit 2，全部原始记录保留。
- 实际 Zig 0.16.0 LLVM ReleaseFast full-v3；Highway 用 Clang 21.1.8 / GCC 13.3.0 static AVX2。没有 LTO、native ISA 或 fast-math。
- 九对象各编译一次，两种布局共用同一批对象。每种布局 **20 个独立、64-byte 对齐且不重叠的 adapter**；oldA/oldB 分别编译、不同地址、normalized graph 相同。
- 两布局各 **1,020 条 check-only 行**及额外 **1,020 个高位 mask 检查**通过，所有 elapsed_ns 为零。`LoadMaskBits` 使用完整八字节对象，register 后缀为正零。
- Zig **24 个**、Highway **16 个** entry/layout 组合的实际对象审查通过。候选仍有容量/循环/奇数余块分支和 mask-byte 栈写；没有向量 spill。旧 register 路径含栈结果缓冲区；Highway 保留真实运行期 count 与 FirstN 开销。
- 父独立核对 **25,916/25,916 非缓存文件，493,351,656 B**。直接 ELF PT_LOAD 解码覆盖两份候选 128 B 表和四份 Highway 512 B 表，并抽查四个实际入口。完整 closure 使用已审阅原 validator，不冒充整套第二实现。

包内保留 119 条命令、238 streams 和全部三个预声明非零。Python mock 的 SCREEN 文本及 synthetic timing-shaped CSV **不是**计时结果。初始 SOURCE ONLY / NOTRUN 是不可改的历史快照；当前构建状态见 control `FINAL.json`。

## 固定计时边界

后续仅允许单独授权的一次 screen：CPU4 forward→reverse，CPU24 reverse→forward；四个进程串行、零重试。固定 blocks `[1,128,4096]` × 17 patterns × bits/predicate × store/register = **204 conditions**，五槽、20 平衡轮，共 **81,600 raw rows、816 cells**。此处尚不声称执行。

每轮配对计算 oldA/candidate、oldB/candidate、两编译器 Highway/candidate、minAA/candidate、minHighway/candidate，再取单进程 median。不做 A/A 后验归一化或 overhead 相减。所有负 cells 和负 rounds 必须保留；初筛不是正式准入。

单块测量包含间接 ABI 调用、返回边界检查与三次 checksum；register wrapper 包含 load/store。u64 初筛不支持浮点 predicate、NaN、整段压缩、冷缓存、Parquet 或业界最佳结论。

## 完整归档

[benchmark-build-check.tar.gz](benchmark-build-check.tar.gz)：**42,631,626 B，25,937 个 regular files**，包括原始 25,916 evidence 文件、外层终结收据、父审与预先冻结的独立初筛分析器。

```text
archive SHA256: 24a2c473fbf4e4ca4e95ecce736b0ccd5f2a168d07f9e7373142e4f5a0c34c57
MANIFEST.json SHA256: 31353dc8aeeaf82b6a7e5e291af37f011f420cdaa7bf9a32410d88533f9f36bd
original EVIDENCE.sha256 SHA256: a0194bc039a2211ea2800a95d0595ed59112b33c5a9ad5fb3bc73ddf5d179063
build manifest SHA256: ed140acda5193b5feb645c20026dd77261ac340e96dad3b5b0ea04dae71e2f1a
protocol SHA256: e3b72ffddb5ca5a75835ceb0e89b009304ecbe4eaeac4f96117cc6eb1a093361
```

封存后重新打开压缩归档，对每个成员校验 SHA 和完整文件集合通过。包内 `MANIFEST.json` 记录相对路径、SHA 与大小；其自身由上述外部摘要及 archive SHA 绑定。`package.py` 是封存收据，不应在解包目录误执行；它使用历史原路径。

只排除原 `FINAL.json` 已明确列出的六个编译 cache 根与 linker-selection symlink；没有裁去失败、源码、实际对象、ELF、原始 check CSV、审查或 synthetic fixtures。固定 Highway 完整源码、许可和 archive 位于另行发布的 validation 包，不伪造 `.git` 身份。

归档身份检查无需编译器或计时；历史 reproduction 工具中的绝对路径在另一主机需显式重映射。文件完整性通过不能代替重新执行测试、机器码语义审查或性能准入。
