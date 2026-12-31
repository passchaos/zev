# AVX2 32 位块压缩

8 个 `u32/i32/f32` lane 的公开 `Block.compress` 和 `Block.compressStore` 使用同一张 2 KiB 控制表。表项沿用稳定字节重排的次序，符号位标记有效输出前缀。`VPMOVSXBD` 扩展八个控制字节，`VPERMD` 保持选中项顺序。寄存器返回值用符号位清零其余 lane，精确写入由 `VPMASKMOVD` 完成。掩码和数据经原有公开接口传入。 [实现](../../src/ops/compact_wide_x86.zig)

## 四核计时

Zig 0.16.0、Clang 21 的 x86-64-v3 同 ELF 对照固定在 i9-13900K 的 CPU 6、8、18、20。发布版 `348c35c` 的两条 A/A 标签调用同一公开入口。Highway `cf2ce3b1` 以 AVX2 `CompressBlendedStore` 实现精确写入，寄存器 `Compress` 附加同样的正零后缀。合成输入测量 128 或 4,096 个块，位图和向量谓词分别计算，保留八分之一、二分之一或八分之七的元素。每核三个独立进程，每个条件 13 轮，先算各进程的时间中位数，再汇总相对比值。 [构建、样本与指令](archives.md) (`compress_dword_avx2/blocks.tar.gz`)

| 混合输入 | P 核，Highway / Zev | E 核，Highway / Zev |
|---|---:|---:|
| 位图，精确写入 | 1.276–1.865× | 1.897–2.532× |
| 向量谓词，精确写入 | 1.196–1.362× | 1.252–1.365× |
| 位图，寄存器压缩 | 1.410–2.006× | 2.766–2.872× |
| 向量谓词，寄存器压缩 | 0.991–1.143× | 1.322–1.335× |

在 4,096 块的 P 核稀疏谓词中，按实际命中数提前返回的候选需要逐块判断，精确写入最低为 Highway 的 0.678×。最终路径在目标切片为空时提前返回。满容量调用的循环无需按命中数分支。全空和全满的数据保留在归档。 [两种分支的原始结果](archives.md) (`compress_dword_avx2/blocks.tar.gz`)

同样的公开入口也对 Chicago INT32 无损投影与 cuDF INT16 拓宽值处理了各自的原生有效位图，只计整八行块。每核、每列和每个入口有 72 个配对轮次，校验密集前缀或带正零后缀的寄存器输出，并检查哨兵。相对 Highway，Chicago 精确写入为 1.056–2.003×，寄存器为 1.389–2.843×。cuDF 精确写入为 1.189–2.053×，寄存器为 1.509–2.831×。 [真实位图、范围及来源](archives.md) (`compress_bitmap_into/bulk.tar.gz`) · [真实位图分层数据](archives.md) (`compress_dword_avx2/blocks.tar.gz`)

## 边界和回归

ReleaseSafe 核心与内存门禁通过 77 项。三种类型的全部 256 个掩码覆盖精确容量、额外容量、空掩码与保护页，逐位确认负零和 NaN 载荷。x86-64-v3 的 Debug 和 ReleaseFast 定向测试在真机及 QEMU 8.2.2 通过。x86-64 baseline 的标量回退也在 QEMU 通过。整段压缩探针与 `348c35c` 的 `.text` 和 `.rodata` 逐字节相同。 [保护页测试](../../tests/guard_pages.zig) · [机器码回执](archives.md) (`compress_dword_avx2/blocks.tar.gz`)

## 后续公共写入契约验证

新增 [dword/qword 只读剩余容量测试](compress_validation.md)，四配置各 9,792 次公开调用通过。目标后缀可读但不可写，补足单纯比较哨兵值无法发现同值写入的缺口；四项已成功编译的零/非零输出变异均被执行期保护故障拒绝。这是独立测试改进，不产生新的性能或 Highway 对照结论。

## 后续静态复审：历史 Highway 位图包装器的契约缺口

2026-12-24 重新取得真实固定源码 `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，发现 [Highway 同版本文档](https://github.com/google/highway/blob/cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66/g3doc/quick_reference.md#L1434-L1438) 要求 `LoadMaskBits` 的参数至少有 **8 个可读字节**，即便只初始化一个字节。历史 `blocks.tar.gz/highway.cc:18,40` 分别传 `mask+i` 和单字节局部 `&bits`；驱动的末块及单块验证没有提供此保证。

固定 AVX2 的 4×u64 / 8×u32 实现实际只 `CopyBytes<1>`，能解释历史运行为何通过，但**不能把实现恰好少读当作满足其公开前置条件**。本页历史位图成绩、真实位图成绩及 Highway exact 保护页调用因此保留为该冻结实现的观察，不能作为严格遵循双方公开契约的完整领先/准入证明；使用 `Lt` 直接构造掩码的向量谓词分支不涉及这项缺口。Zev 自身的保护页测试也不因此失效。

原源码、ELF、CSV 和归档均不改写。后续对照须在新的 Highway 包装器中把每个掩码存入可读的 `uint64_t` 再传地址，并重新验证、测量；不能将旧结果冒充修正后的成绩。新取源码归档来自 [精确 codeload URL](https://codeload.github.com/google/highway/tar.gz/cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66)，HTTP 200、3,833,578 bytes、SHA-256 `e12203b72e0e561bc28cc0a91a57323a94dad3a3b245d4898b9837a5a3437950`，312 个源码文件与解包逐项一致；本次只下载及静态复审，**没有新编译或性能结果**。它是无 `.git` 的上游快照，不伪造旧构建脚本要求的 Git checkout。
