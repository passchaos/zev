# 64 位压缩：独立真实列输入冻结

**性能状态：NOTRUN。** 本项为后续独立验证固定输入与标量参考，不修改生产算法，不运行 C0、Highway 或 SIMD 可执行程序，也不改变当前 204-cell 合成初筛协议。

三个输入全部复用历史归档，既不是本轮新采集，也不是全新未见的行业数据。它们尚未用于本轮 C0 的性能挑选或测量；历史实验曾使用这些列。没有根据旧成绩选列、裁剪、重排或删除零频 mask。

## 固定输入

| 列 | 行数 | 有效 | null | 四行块 | 历史类型 |
|---|---:|---:|---:|---:|---|
| chicago | 10,000 | 4,973 | 5,027 | 2,500 | DOUBLE / float64 |
| cudf_fraction | 1,000 | 750 | 250 | 250 | DOUBLE / float64 |
| cudf_time | 1,000 | 750 | 250 | 250 | INT64 / time64us |

每个元素按原始八字节位模式搬运，不能把 DOUBLE 数值转换为 uint64。所有无效行当前均填八字节零。每连续四行生成一个完整的 little-endian u64 mask 对象，高 60 位为零；未来传给 Highway `LoadMaskBits` 时须满足完整八字节可读及本机表示要求，不能传单字节 nibble 地址。

三列都整除 4 和 8，没有残块或未用 bitmap 尾位。通用参考另以 rows 0–13 检查残块；未来不足四行时，只能精确读取实际行并使用单独初始化的 scratch，或走 scalar tail，不能越界读取、丢尾行或把 padding 当成真实输入。

独立逐行和逐块字节 oracle 的 dense 输出相同，并与历史 `dense.bin` **3/3 逐字节一致**。另外保留逐块正零后缀的 register 参考、每块 count、16 种 mask 的完整分布及 validity/mask runlength histogram；oracle count 只能用于验证，不能只给某个计时对手免费使用。

## 来源与限制

主来源为已发布的 `compress_bitmap_into/bulk.tar.gz`，SHA256 `dc285ef9681c84b8b7f17508ac964e8193735c9d44f1eebcc8eb19697e2ffea9`。重新核对相关 **13/13** 内层成员、已解包文件和新副本。另从五个既有归档核对 **28 个相关成员**，保留两份原始 Parquet、历史提取脚本、元数据及 cuDF Apache-2.0 许可。

历史来源记录指向 cuDF `d22b593fb2ad47c401d8bf99d1847703288e56e2` 的 `replace_multiple_rows.parquet` 与 `cpp/examples/parquet_inspect/example.parquet`。本地原件 SHA256 和 Git blob SHA1 与历史记录匹配，primitive 的 NaN-null 填充到本次 zero-null bulk 的字节关系也已复核。但：

- **没有新下载或新的 Parquet 解码**，没有恢复 PyArrow，也没有重新读取 footer/schema。提取语义仍依赖所保留的历史脚本和记录。
- 没有独立认证远程 commit/tree 归属或签名；SHA 一致不能代替远程来源认证。
- fraction/time 来自同一个文件。三列只有两份公开测试/示例原件，不是三个独立生产来源，更不是行业总体代表性证明。
- 本项不验证 SIMD 实现、严格访存行为、吞吐、完整 Parquet 读写或生产端到端收益。

完整来源链、原始 URL、每个缺口和所有分布都在包内 `README.md` 与 `reports/`，不以摘要取代原件。

## 归档与父侧复核

[real-columns.tar.gz](real-columns.tar.gz)：**1,306,893 B，71 个文件**；解包顶层 `qword-real-columns/`。

```text
archive SHA256: 7ff557fe01a13446d0257cdd3856812b654a57887e3801b227b62d333f37f3f8
FREEZE.json SHA256: 2e03625dc214554279c67f12520707085bad3228bb27b17e10da0988b713f58c
SHA256SUMS SHA256: a4ad0a2f3051073a25c2f27baec3845ea8376b49bd6dfc9cff595686e480874e
```

父侧先复核原归档来源链，再新解包以普通 Python 和 `-O` 运行只读 verifier。**69/69 内容 SHA、两份原始 Parquet 身份、三列字节关系、全部 16 个 mask 及 56 个尾部自检通过**；两个模式的 stdout 逐字节一致。验证前后 71 个文件的集合、内容、大小、mode、mtime 均不变。

```sh
python3 -B /path/to/qword-real-columns/scripts/verify.py
python3 -B -O /path/to/qword-real-columns/scripts/verify.py
```

只需 Python 3.10+ 标准库（实测 3.12.3），不需要编译器、PyArrow、旧实验目录或网络。`--source-chain` 是可选的原始材料复核，需要包内历史路径指向的本地归档和旧解包目录；普通 portable replay 不使用这些路径。不要在冻结目录重新运行 prepare/freeze 脚本。

未来实验须另行冻结计时与统计协议，按 `chicago → cudf_fraction → cudf_time` 保留三列全部行和结果。允许预先声明重复完整原列 pass，不允许按成绩选 subset。**数据准备通过不意味着候选准入或业界领先。**
