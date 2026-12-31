# imx 完整 AVIF 解码中的饱和窄化写入

imx 隔离实验 `467835e883f26acbc4a4a4cde3f563fa34e2c4f1` 从 `83cc6291f` 比较 Zev `b24460a` 与 `08237d3`。两个版本共用 AVIF 解码器与派发逻辑，候选应用融合饱和窄化和 RGBA 写入的补丁。证据来自 imx `dcb0d9132cbd05b0abc32851d6bd5910f5ca9998`。[原始证据与复现命令](archives.md) (`imx_avif_i420_decode/receipt.tar.gz`)

固定语料的 12 个公共 i420 颜色转换目标几何平均为 **1.166502×**，每个目标的配对区间均高于 1。另有十个签名控制。独立回放验证 514 对转换样本、248 对整解样本和十个真实文件的路径及像素。Ducky、Kodim03、Kodim23 和 `csp0` 的 caller-buffer 与 owned 路径分别命中 32,757、48,640、48,640 和 7 个向量块。其余六个控制均为零。两种输出 API 的完整像素逐位相同。

| 完整 caller-buffer 解码 | 配对 A/B | 95% 区间 |
|---|---:|---:|
| Ducky | 0.999535× | 0.994081–1.009158 |
| Kodim03 | 1.001304× | 0.995216–1.006962 |
| Kodim23 | 0.999498× | 0.993252–1.002250 |
| Dog 控制 | 0.999218× | 0.984341–1.001910 |

三个计时目标的整次解码几何平均为 1.000112×，四条 A/B 区间均跨过持平。分开的 Ducky 样本中，候选颜色转换符号占用户态周期样本的 1.53%。该数字是采样量，完整解码表采用独立计时。

归档 SHA-256 为 `95bead81972e9424d52350319c72a8084180937156677818cf12b8552b069f98`。从 Zev 根目录执行离线核对。

```sh
receipt_dir=$(mktemp -d)
tar -xzf docs/evidence/imx_avif_i420_decode/receipt.tar.gz -C "$receipt_dir"
python3 -B "$receipt_dir/tools/benchmarks/avif_i420_narrow/verify.py" \
  "$receipt_dir/docs/evidence/avif-i420-zev-narrow-2026-12-22"
```
