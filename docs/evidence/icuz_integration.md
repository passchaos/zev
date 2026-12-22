# ICUZ 排序路径的静态接入验证

在 ICUZ `427c1f26f` 与 regexz `7c5180cc` 的 Git 快照上运行 ICUZ 的公开 `sortKeyInto` 和 `collationElementsAlloc`。实验构建沿用 ICUZ 的模块入口、regexz 依赖和默认后端选项。用原版 Zig 从源归档获取 Zev `015433e`，依赖以 URL 和包哈希解析。切换点只加在 `scalar.countCodepoints` 入口，使用生成模块的 `.direct`，保留原始固定 32 lane 循环供编译时关闭 Zev。比较 Zev 的可移植 `countIf` 与显式 NEON UADDLV。排序、解码和内存分配沿用快照里的 ICUZ 实现。

## 正确性及实际调用

每个产物对照逐字节标量判定检查 9,989 个计数输入，其中 1,543 个紧靠保护页。计数契约是统计非 continuation 字节，包含无效 UTF-8。七种有效形状各在 16 个地址偏移下执行，两份公开 API 的结果逐字节比对序列化后的全部排序权重及 collation element 字段。14 份短、长无效输入均要求两个排序 API 返回 `InvalidUtf8`。

两份单独的 ReleaseSafe 插桩构建逐次检查真实入口调用。112 个有效排序键中，64 个长输入调用计数，48 个短输入避开计数。112 个 element 查询全部调用。ReleaseFast 计时关闭插桩，最终可执行文件与指令审计通过摘要关联。撤销构建仅关掉编译选项，检查同一份 ICUZ 源码和逐字节结果。

## Apple M5 Pro 测量

全部编译和审计完成后，串行启动 54 次独立进程。每轮三种后端交错，18 轮平衡每个后端的执行位置。每次先预热同一输入，再计量固定次数。排序键复用输出容量，element 调用包含实际分配和释放。每个样本核对返回值总和，完整内容的差分在计时前单独执行。

表中为原始固定 32 lane 与 Zev NEON 的配对加速比。大于 1 表示 Zev 更快。完整 [结果](icuz_integration/summary.json) 记录三种后端的中位数、p95 和配对 95% 区间，[原始采样](icuz_integration/samples.ndjson.gz) 共 1,134 条。

| 输入 | 单独计数 | sortKeyInto | collationElementsAlloc |
|---|---:|---:|---:|
| 511 B 混合文本 | 1.387× | 1.018×（短输入对照） | 1.052× |
| 512 B 混合文本 | 1.562× | 1.007×（短输入对照） | 1.040× |
| 513 B 混合文本 | 1.566× | 1.005× | 1.051× |
| 8 KiB ASCII | 1.724× | 0.990× | 0.960× |
| 8 KiB 中文 | 1.719× | 1.009× | 1.031× |
| 32 KiB 混合文本 | 1.846× | 1.007× | 0.999× |

四个确实调用计数的 `sortKeyInto` 形状，其 NEON 置信区间均跨过 1。8 KiB ASCII element 查询的区间为 0.953–0.971。可移植计数在 512 B、513 B 和大输入约为原始固定宽度的 0.83–0.85×。因此保留 ICUZ 原路径。该批只量过一个消费方宿主，不为运行时选择候选分界。

原版 `.text` 为 554,164 字节，可移植版和 NEON 版分别为 553,768 与 554,028 字节，撤销版回到 554,164 字节。Zev 两份性能产物均通过对象与最终程序 ISA 审计。[可移植版](icuz_integration/isa-portable.json) · [NEON 版](icuz_integration/isa-neon.json)

## 复现

```sh
python3 tools/check_icuz_integration.py --icuz ../icuz --regexz ../regexz \
  --zig /path/to/zig --audit-python /path/to/audit-venv/bin/python \
  --objdump /path/to/llvm-objdump --output /tmp/icuz-integration
```

该实验使用 arm64 macOS 基线，以包含中英文、数字、组合字符和补充平面字符的固定输入反复调用同一公开入口。它衡量 ICUZ 排序函数的完整单次调用，但没有回放 ICUZ 部署流量或进行运行时 Plan 选档。两个上游工作树直接使用 Git 对象，接入修改留在隔离快照内。
