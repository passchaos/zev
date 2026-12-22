# 整数极值归约与 AVIF 消费证据

`minMaxInt(T, src)` 同时计算整数切片的最小值和最大值。本报告验证 `269aabc`。长输入用两组累加器处理完整向量。末尾的完整向量可与已处理元素重叠，所有读取都落在输入内。短输入在可用时使用 128 位向量。保护页测试覆盖 `i32` 和 `u16` 的两侧页边界。

## 原语性能

i9-13900K CPU 6，Zig 0.16 LLVM ReleaseFast x86-64-v3 和 GCC 13.3。三个元素类型各测 20 个长度。每个长度独立启动 5 次，每个进程交错执行 20 轮。每轮比较 Zev、原标量循环及三种基于 Highway 的实现。Highway 对照使用 1、2 或 4 组累加器，短输入使用 128 位向量。每个长度按耗时中位数选最快的 Highway 对照，再取五个进程配对加速比的中位数。已从原始数据复算 30,000 个样本。

| 元素 | 128–65,536 元素对最快 Highway 的范围 | 几何平均 | 对标量的几何平均 |
|---|---:|---:|---:|
| `i32` | 1.244–1.579× | 1.432× | 7.286× |
| `u8` | 1.233–1.764× | 1.552× | 21.841× |
| `u16` | 1.102–1.789× | 1.469× | 12.973× |

短长度仍有差距。单元素输入比标量慢，`u16` 的 4、7 和 64 元素行分别是最快 Highway 对照的 0.834×、0.846× 和 0.920×。16–65 元素测量行的几何平均分别为 `i32` 1.177×、`u8` 1.537× 和 `u16` 1.135×。 [原语汇总](integer_extrema/primitive_summary.json.gz) · [原始样本](integer_extrema/primitive_samples.ndjson.gz)

后续 Zev 在同 ELF 加入了字节和半字的短路径，并加强了 Highway 短输入对照。 [两核短切片复测](integer_extrema_short.md)

## 完整 AVIF 解码

在 i9-13900K CPU 8 上，用 Zig 0.16 ReleaseFast x86-64-v3 测量公开的 `AvifDecoder.init` + `decodeInto`。四张计时图各取 31 对 A/A、31 对 A/B。A/A 的配对中位数为 0.989748–1.006542×，四个 95% 区间均覆盖持平。A/B 的几何平均为 **1.040359×**，最大逐对峰值 RSS 比为 1.006169，分配次数、请求字节和峰值存活字节逐对一致。

| 输入 | 完整解码 A/B | 95% 配对区间 | 每次解码的 i32 residual / u16 prediction 调用 |
|---|---:|---:|---:|
| Ducky | 1.037279× | 1.025239–1.049561 | 3,883 / 3,883 |
| Kodim03 | 1.032569× | 1.021931–1.051061 | 7,734 / 7,734 |
| Kodim23 | 1.037269× | 1.030612–1.048031 | 5,414 / 5,414 |
| Dog | 1.054454× | 1.045551–1.075900 | 1,018 / 1,018 |

十张 AVIF 的完整像素哈希与历史记录逐图一致，两种输出 API 的极值计数和汇总值也一致。当前语料走 `i32` residual 和 `u16` prediction，两种 `u8` 路径和 strided `u16` 路径计数为零。ReleaseFast 的真实 residual 和 prediction 符号分别包含 YMM `VPMINSD/VPMAXSD` 和 `VPMINUW/VPMAXUW`。 [AVIF 汇总](integer_extrema/avif_summary.json) · [原始配对](integer_extrema/avif_samples.ndjson.gz) · [路径审计](integer_extrema/avif_audits.json.gz) · [消费符号反汇编](integer_extrema/avif_extrema.asm.gz)

## 重跑

核心和保护页测试分别在 x86-64-v3 Debug 和基线 x86-64 ReleaseSafe 通过。AArch64 和 RISC-V 64 的 ReleaseSafe 核心测试在 QEMU 下各通过 38 项。

用 Zig 0.16.0 和 Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`。在 Zev `269aabc` 的工作树根目录运行原语基准，输出目录需为新目录。

```sh
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_minmax.py --highway /path/to/highway \
  --cpu 6 --rounds 20 --processes 5 --output /tmp/zev-extrema-primitive
```

AVIF 实验使用同一 ELF 的 `scalar` 和 `zev` 参数。Meridian 的连续 i32 residual 及连续 u8/u16 prediction 扫描接入 API。带跨行步长的 prediction 复用原逐行扫描。两种模式都使用原有 imx AVIF 解码和输出 API。

从 [依赖提交清单](integer_extrema/consumer_revisions.json) 准备 detached worktree。八个仓库及本 Zev 版本需位于同一父目录，Zev 目录命名为 `zev`。在 Zev 根目录执行下列命令，`extrema_trial` 指向该父目录的绝对路径。

```sh
evidence_dir=$PWD/docs/evidence/integer_extrema
git -C "$extrema_trial/imx" apply --unidiff-zero "$evidence_dir/imx.patch"
git -C "$extrema_trial/meridian" apply --unidiff-zero "$evidence_dir/meridian.patch"
for optimization in ReleaseSafe ReleaseFast; do
  (
    cd "$extrema_trial/imx" || exit
    systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
      zig build install-avif-i420-real -j1 -Doptimize="$optimization" \
      -Dcpu=x86_64_v3 -Dexternal-codecs=false --prefix "../$optimization" --summary all
  ) || exit
done
systemd-run --user --scope -p MemoryMax=25G -p MemorySwapMax=0 --collect -- \
  python3 tools/benchmark_avif_minmax.py "$extrema_trial" --skia /path/to/skia \
  --libavif /path/to/libavif --cpu 8 --pairs 31 --output /tmp/zev-extrema-avif
```

[输入清单](integer_extrema/avif_inputs.json) 固定了 10 张 AVIF 的输入与整图像素哈希。ReleaseSafe 核对 `decodeInto` 和 owned API 的调用数、元素数、极值总和及 I420 选路。ReleaseFast 禁用极值计数，计时边界为 `AvifDecoder.init` 到 `decodeInto`，每个独立进程取三个计时样本的中位数。每对交换前后顺序，A/A 两臂均用原实现，A/B 第二臂用 Zev。
