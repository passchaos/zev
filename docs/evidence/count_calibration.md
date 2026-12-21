# 冻结文档负载的完整 Plan 复验

本批完成设计 §7.2 在文档行计数场景中的离线训练与独立复验。候选仍未成为默认策略。原始报告与样本归档在 [count_calibration/](count_calibration/)。这是真实文档扫描负载，不是生产 ICUZ 的调用 trace，也不替代其他内核的校准。

训练使用冻结的 design/intrinsics 文档，共 514 次行调用、43434 字节；复验使用不相交的 README/真实负载文档，共 149 次行调用、11483 字节。来源文件、调用长度分布、UTF-8 codepoint oracle 与银行文件摘要见 [count_corpus/](count_corpus/)。

逐行执行完整具名 Plan，包含长度变化和实际函数地址选择；每行核对真实绑定地址与声明分界一致。复验的 32 字节计划实际分成 85 次 base 与 64 次候选调用。14 条路径都要满足完整累计结果；native 内联扫描在同一个 native 批量边界内遍历全部行，没有在每行额外增加 C 包装调用。

训练只比较 none/16/32/64/128/256/512 分界，选中 32。最佳合法对照也只根据训练选择，为 native_inline；随后完成全部编译，再用未参与拟合的数据运行五个独立进程。每个进程按正反顺序交错 28 轮，记录原始样本和配对 95% bootstrap 区间。

| 完整复验路径 | 每次文档扫描的中位数（ns） |
|---|---:|
| baseline Plan | 641.15 |
| 32 字节 planned Plan | 593.39 |
| native inline | 522.79 |
| Highway dynamic | 599.72 |
| Fearless dynamic | 643.03 |

五个独立进程的配对加速比：相对 baseline Plan 为 1.089，95% 区间 1.077–1.097；相对训练选中的最佳合法对照为 0.880，区间 0.877–0.892。关键长度 31 还出现了可重复的超过 3% 的退化。因此最终决定是 **retain conservative default**；没有改变 `requires_len`、reference 输出或默认库策略。

`check_performance_evidence.py` 从归档重新校验压缩/原始摘要、采样顺序和统计结果，重做训练选择、最佳对照选择、独立进程区间以及关键退化判定。它验证本次 count 策略决定，不声称整个设计已完成。

```sh
python3 tools/calibrate_count.py --highway /path/to/highway \
  --fearless /path/to/fearless_simd --output /tmp/count-calibration
python3 tools/check_performance_evidence.py
```

剩余工作包括其他部署场景、词向量/CRC/Huffman 的完整对照以及平台执行。当前数据支持保留基线，不支持把 NEON 候选提升为通用默认建议。
