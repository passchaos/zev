# NEON 全宽字节查表

`Block(u8, width)` 的查表索引覆盖整个逻辑表，越界结果为零。AArch64 的 LLVM 后端通过原版 Zig 0.16 直接调用 LLVM TBL2/TBL4，寄存器分配器负责选择连续表寄存器。编译期求值、没有 NEON 或其他编译后端都保留原语义。参考 Highway 的 NEON 双表重排和 jxl-rs 在噪声插值循环外准备查表数据的做法。jxl-rs 的 BF16 LUT 使用 16 字节表，宽表收益来自下面的 PNG 对照。[Highway NEON](https://github.com/google/highway/blob/63b07a61fa8db942df81ef573bff4400c5442986/hwy/ops/arm_neon-inl.h#L6409) · [jxl-rs 噪声插值](https://github.com/libjxl/jxl-rs/blob/183b96192edcc6ae24903252da94398b5c9f9233/jxl/src/render/stages/noise.rs#L206)

| 入口 | 结果字节数 | 最终指令 |
|---|---:|---|
| 单表 32 | 32 | 2 条 TBL2 |
| 单表 64 | 64 | 4 条 TBL4 |
| 双表 16 + 16 | 16 | 1 条 TBL2 |
| 双表 32 + 32 | 32 | 2 条 TBL4 |
| 双表 64 + 64 | 64 | 8 条 TBL4，加索引偏移和合并 |

macOS 和 Linux 的最终产物中这五个符号都无调用指令，指令经基线 NEON 复审。本机实际执行全部五个符号，共 1,280 次输入，覆盖所有 256 个索引及每个输出 lane。Debug、ReleaseSafe、ReleaseFast 通过已有全宽语义测试和编译期求值检查。无 NEON AArch64、x86 v3 与 Wasm SIMD128 的回退交叉编译也通过。Linux 产物的执行由 CI 验证。[macOS 指令及执行](palette_lookup/macos.json) · [Linux 指令](palette_lookup/linux.json)

## imx 调色板展开对照

编译 imx `37d2bee3` 的原始 `fillRgbWordLookup` 和 `expandRgbWords`。用固定版本中的 16 色和 35 色索引 PNG 提取真实调色板与索引面。重复拼接固定索引面提供较大工作集，短输入取原图前缀。Zev 以 16 像素为一批查找三个通道，再执行 ST3，尾部精确写入。取相同颜色字节并保留输出两侧的哨兵。四种路径交错测量，分别计量表已准备好与每次重建表的成本。5 个独立进程各采 16 轮，共 11,520 条计时。实测产物的 `.text` 为 257,544 字节，包含四种实现和测量程序。[原始样本](palette_lookup/samples.ndjson.gz) · [配对区间](palette_lookup/summary.json) · [实测产物指令](palette_lookup/consumer.json)

| 35 色输入 | 计量范围 | imx | 多次 TBL1 | 多寄存器 TBL |
|---|---|---:|---:|---:|
| 297 像素 | 展开 | 40.68 ns | 29.35 ns | 22.77 ns |
| 297 像素 | 表准备与展开 | 55.94 ns | 46.03 ns | 40.65 ns |
| 19.46M 像素 | 展开 | 2.804 ms | 2.067 ms | 1.376 ms |

采用已验证的 AArch64 查表后端。PNG 对照只覆盖索引展开，15 和 31 像素等短输入仍有退化，完整解码和更多设备的收益待测。imx 的生产路径继续使用自身的选择策略。

```sh
python3 tools/benchmark_palette_lookup.py --imx ../imx --zig zig --output /tmp/zev-palette
```

采样脚本需要 Pillow 读取索引面。它用 `git show` 从固定提交读取源与测试图像，不改 imx 工作树。
