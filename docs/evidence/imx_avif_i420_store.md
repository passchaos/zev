# 将饱和窄化合入 AVIF 的 RGBA 写入

`Block(i32, .{ .fixed = 8 }).storeInterleavedNarrowSat(u8, 4, dst, channels)` 将四个源通道逐 lane 饱和到字节，写出连续的 8 个四通道像素。接口也支持 `narrowSat` 的其它整数宽度与 2/3/4/8 通道。写入只需元素对齐和足够的目标容量，编译期使用通用实现。

LLVM AVX2 路径使用两条 `VPACKSSDW` 和一条 `VPACKUSWB`。超出 `i16` 正范围的值在第一次饱和后仍大于 255，第二次饱和得到 255。负值由第二次饱和转为零。各 128 位 lane 内再用一条 `VPSHUFB` 完成交错，最后一次写入 32 字节。

隔离 imx 工作树从 `77391436fcf00c7bbcffd435ed26d4699114799b` 构建。基线使用生产 `convertI420Opaque8Into` 及 `b24460a` 的四通道写入。候选在同一个消费者内先做原有的舍入移位，再由新接口统一饱和与写入。两份完整产物中的热路径分别使用 6 条和 0 条显式整数钳制指令，均通过 x86-64-v3 指令审计。[消费补丁](imx_avif_i420_store/consumer.patch) · [构建记录](imx_avif_i420_store/build.json) · [实测制品指令](imx_avif_i420_store/codegen.json)

消费测试直接调用 imx 公共 `convertDisplayYuvInto`。12 个目标覆盖 BT.601、709、2020 的全范围和有限范围，以及 1920×1080、1919×1079 两种尺寸。两边逐对验证来源 SHA-256、完整输出 SHA-256、检查和与分配指标。其余 10 个固定输入核对结果签名，包括其它色度布局、显式 siting、10/12 位及缩放。输入由 imx 冻结计划生成，计时范围为颜色转换。

## 配对结果

在 i9-13900K 逻辑核 8 使用 Zig 0.16 ReleaseFast x86-64-v3。每个目标在 A/A 和 A/B 分别运行 21 对，交替执行顺序，每个进程取三轮共 15 次转换的中位数。10 个控制各核对一对输入、输出和分配指标。保存 514 对完整记录，全部输出与 imx 冻结计划的签名一致。[原始样本](imx_avif_i420_store/samples.ndjson.gz) · [统计](imx_avif_i420_store/summary.json)

| 对照 | 目标行 | 配对中位数范围 | 几何平均 |
|---|---:|---:|---:|
| A/A | 12 | 0.98858–1.00557× | 0.99905× |
| A/B | 12 | 1.15510–1.17914× | 1.16929× |

所有 A/B 行的 95% 区间均高于 1，区间跨度为 1.11203–1.19793×。最大 A/B 峰值 RSS 比率为 1.000731×。BT.601 有限范围的 1920×1080 用例从 2.142 ms 降至 1.843 ms。隔离实验使用生产转换代码与固定输入。imx 后续复验的完整解码表见 [真实 AVIF 回执](imx_avif_i420_decode.md)。

Zev 的 8 项布局测试在 x86 LLVM Debug、ReleaseSafe 的真机和 QEMU 上各通过一次，AArch64 QEMU ReleaseSafe 也通过 8 项。新用例覆盖 `i32` 极值、两级饱和分界、编译期求值、其它整数宽度及目标紧贴保护页的精确写入。Wasm SIMD128 完成 ReleaseSafe 编译。隔离 imx 的两个转换测试以独立 `i64` 参考核对尺寸、矩阵、非对齐步幅和完整 `u16` 源样本范围，均通过。

在 `77391436f` 的隔离 imx 工作树按构建记录生成基线。应用 `git apply --unidiff-zero` 和归档补丁后生成候选，两个命令指向各自的 Zev 工作树。从 Zev 根目录运行配对。

```sh
plan_file=$(mktemp)
gzip -dc docs/evidence/imx_avif_i420_store/plan.json.gz > "$plan_file"
taskset -c 0 python3 tools/benchmark_imx_i420.py --before /path/to/baseline \
  --after /path/to/candidate --plan "$plan_file" --cpu 8 --output /tmp/zev-imx-i420
```
