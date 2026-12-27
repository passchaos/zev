# 完整设计的当前差距

本页按 [design.md](design.md) 的要求核对代码与证据，RVV/线程执行审查基准为 `16e2e36`（2026-12-22），后续其他 OS 构建与公开报告修正单独记录。[implementation.md](implementation.md) 保留逐项清单与历史批次；本页集中描述当前仍需完成的工作。编译、目标执行、最终 ISA 与硬件性能分别判断。

普通 Zig 内核、Block/mask/尾部、标准标量与切片 ABI、多版本对象、具名 Plan、长度策略、真实探测、explain、对象身份、外部归档消费和优化撤销均已有实现及验证。当前不能把整个设计标记为完成。

`0648229` 的 [CI](https://github.com/passchaos/zev/actions/runs/50984328565) 两个 RVV guest 任务已成功：真正的生成 thread Plan 在 VLEN 128/256/512 与无 V 下共验证 131,328 输入，包含保护页、OFF/ON 后重新解析和实际 build_id，见 [ci.json](evidence/rvv_runtime/ci.json)。本项目标执行缺口已经关闭；整个 native 矩阵仍未完成，QEMU 不证明硬件吞吐。

## 需要收口的验收

| 范围 | 已完成 | 当前差距与完成条件 |
|---|---|---|
| 线程与执行范围 | ThreadHost seal、非复用 TLS 身份、线程零入口、在线集合与 fork 冷绑定已验证。`cd29896` 在原生 Linux x86/AArch64 及 RISC-V guest 的两个优化等级通过真实 probe I/O 迁移。x86 Linux guest 的两个优化等级验证 CPU 上下线、覆盖不完整与最终集合变化拒绝，以及同一 guest 中不同 vCPU ISA 时的共同能力，见 [x86_hotplug_guest.md](evidence/x86_hotplug_guest.md) | 这些拓扑行为已在虚拟机验证；裸机拓扑变化和完整平台矩阵仍缺证据。调用方改变许可、依赖的 VL 或执行域后须重新解析。 |
| 同版本平台矩阵 | `c8cdb8d` 同提交远端矩阵通过，包含 Linux/macOS/Windows native、Wasm、ARM/SVE/RVV、两档线程与其他专项收据。macOS 三份收据来自同一托管任务。[公开归档摘要](evidence/release_evidence/c8cdb8d_ci.json) | 发布时需要拟发布提交自身的完整矩阵。 |
| 指令和链接配置 | x86/ARM 的最终 ISA、裁剪与 ELF LTO 已有验证；RISC-V 的裁剪、LTO 和异常控制流已复审。Linux x86 Debug 及 FreeBSD 的 C 启动 direct 产物已在无 BMI 客体执行并通过严格基线审计。[Linux Debug](evidence/linux_debug_direct.md) · [FreeBSD direct](evidence/freebsd_direct.md) | Linux x86 Debug 和 FreeBSD ReleaseSafe 的默认 Zig 启动仍有独立 TZCNT 拒绝记录。原版 Zig 0.16 拒绝 Mach-O LTO。[默认 FreeBSD 启动](evidence/direct_other_os.md) |
| 发布门禁 | 按同提交、同工作流和产物摘要核对 19 项配置，已有通过记录。候选归档绑定三平台消费报告与最终标签检查。本机已从候选包验证三种部署并演练隔离签名。性能门禁已复算冻结 count、Vort CRC 和 Hetu lexical；Hetu lexical `native_fixed8` 的双遍历校验融合已用 pinned Highway `cf2ce3b1` 与 pinned Fearless `a0fac979` 四臂对照证伪并回退：窄行（`width = 8`）`1.161×`，但真实 `WIDTH = 4096` 形状 `0.952–0.999×`。同一对照当时测得 Zev 对最快 Highway `0.994× / 0.864× / 0.871×`（6 / 11 / 24 token）；该 13–14% 宽行缺口现已由 `103dbfc` 的守卫精确倒数宽行内核彻底翻正至 **1.218× / 1.205× / 1.282× bestHW** 及 **1.259× / 1.333× / 1.424× bestFS**（见 [lexical_fixed8_wide_x86.md](evidence/lexical_fixed8_wide_x86.md)）。[发布证据](evidence/release_evidence.md) | 新候选归档流程须取得完整远端收据；正式标签仍由发布入口使用发布签名验证。 |
| 真实负载与性能 | 冻结 lexical 端到端已可复现（NaN 只在与 NaN 比较时放宽，有限值仍逐位相等），在 `103dbfc` + `fc75ad0` 落地后重跑库级 `benchmark_workloads.py --workload lexical`（`validated=8580`），Zev `plan_available` 已从初测的 0.973x / 1.541x 跃升至 **P 核 1.507x bestHW / 2.078x bestFS（17 有效形状 1.555x / 2.185x，17/17 全胜）**、**E 核 1.266x bestHW / 2.014x bestFS（17 有效形状 1.311x / 2.112x）**、**未绑核 1.466x bestHW / 2.082x bestFS**（见更新后的 [lexical_x86_end_to_end.md](evidence/lexical_x86_end_to_end.md)）；随后 `lexicalMeans` 的 Gracemont E 核缺口已通过精确三步 Markstein FMA 除法与混合单 16B 解包彻底反转——40 形状 × 4 核（160 单元）4 核 GM 达 **1.4855x bestHW（156/160 胜，最低 0.987x）**、**1.7069x bestFS（160/160 全胜）**，E 核 `w>=16,t>1` 从 `0.8267x` 跃升至 **1.1006x bestHW**，P 核从 `1.4728x` 升至 **1.6117x bestHW（80/80 全胜）**，见 [lexical_means_ecore_x86.md](evidence/lexical_means_ecore_x86.md)；此前 `fixed8` 与 `lexicalMeans` 的 NaN 位模式分歧（[lexical_nan_mismatch.md](evidence/lexical_nan_mismatch.md)）已随 `lexical_wide.zig` 宽行内核一并收敛为 **0 分歧**，并在冻结宽行 `4096:6/11/24` 上以守卫精确倒数乘法反超最快 Highway **1.205–1.282x**（P 核 1.273–1.532x、E 核 1.050–1.165x）及最快 Fearless **1.259–1.424x**，见 [lexical_fixed8_wide_x86.md](evidence/lexical_fixed8_wide_x86.md)。count/lexical/CRC 有真实 Highway/Fearless 对照（x86 真实文档行扫描端到端 5 独立进程配对中位：Zev `specialized_object` 531.5 ns / `native_inline` 508.5 ns 对最快 Highway `native` 896.8 ns 均为 **1.90x** `[1.51–1.92]`，对最快 Fearless `dynamic` 1,090.5 ns 为 **2.22x / 2.21x** `[1.91–2.24]`；训练集选中 16 字节分界，`plan_planned` 614.4 ns 相对 `specialized_object` 为 `0.803x`，故 `retain conservative default` 在 x86 同样成立，见 [count_x86_end_to_end.md](evidence/count_x86_end_to_end.md)）（x86 IEEE/Castagnoli CRC 已完成 8 路 PCLMUL + 3 路并行 SSE4.2 + 256 位 VPCLMULQDQ 混合升级并通过 `.x86_vpclmul` 分发档位接入运行时 `Plan`：流式 `benchmark_crc.py` `>=128B` `plan_available` 对最快 Highway 达 P 核 **8.23× / 9.52×**、E 核 **5.52× / 6.95×**，见 [crc_x86_vpclmul_parallel.md](evidence/crc_x86_vpclmul_parallel.md) 与 [crc_vort_x86_end_to_end.md](evidence/crc_vort_x86_end_to_end.md)）。Vort CRC 和 Hetu Clef-Flash 的冻结调用序列均已完成 AArch64 与 x86-64 双平台完整 Plan 留出复验（x86 Vort CRC 五进程留出：`plan_planned` 在 IEEE 达 **27.45 µs / 79.6 GB/s** 即 **5.30× Highway / 2.07× Vort / `eligible: true`**，在 CRC-32C 达 **0.718 µs / 102.7 GB/s** 即 **7.05× Highway / 157.4× Vort**；x86 Hetu Clef-Flash 五进程留出：`plan_planned` 对最快 Highway 达 **1.550× / 1.077×**、对最快 Fearless 达 **2.354× / 2.173×**，四个完整准备请求生产接入加速 **1.646× / 1.609×**，见 [crc_vort_x86_end_to_end.md](evidence/crc_vort_x86_end_to_end.md) 与 [hetu_lexical_x86_end_to_end.md](evidence/hetu_lexical_x86_end_to_end.md)）。ICUZ 排序（含新增 Linux `x86_64` `baseline`/`x86_64_v3` 双档验证：公开计数 **2.02–4.41×**，`x86_64_v3` 完整 `sort_key`/`elements` 净加速 **1.022–1.041×** 且 `.text -240 B`，见 [icuz_integration_x86.md](evidence/icuz_integration_x86.md)）、Vort 的 stored-gzip 解码与 VHDX 打开及读取（含新增 Linux `x86_64` `VPCLMULQDQ`/`PCLMUL` 双档复验：VHDX 打开/读取 P 核 **133.0× / 127.4×**、E 核 **67.3× / 63.4×**，stored-gzip P 核真实文档 **1.269–1.647×**，见 [vort_format_integration_x86.md](evidence/vort_format_integration_x86.md)）、四个完整准备请求中的 Hetu CPU lexical 阶段均已在隔离源码中验证静态接入、撤销、最终 ISA 与入口耗时。真实 FSE/Huffman 保留单版本负证据。[Vort 格式调用](evidence/vort_format_integration.md) · [Vort x86 复验](evidence/vort_format_integration_x86.md) · [Hetu 请求](evidence/hetu_lexical_integration.md) · [ICUZ 排序](evidence/icuz_integration.md) · [ICUZ x86 复验](evidence/icuz_integration_x86.md) | 其他硬件与部署分布、实际部署中的端到端开销仍待验证。需记录相应冷启动、体积、构建预算和关键负载退化。 |

性能验收不要求每个候选胜出。冻结 count 的候选相对最佳合法对照加速比为 0.880，95% 区间 0.877–0.892，关键长度还出现超过 3% 的重复退化，因此保留基线是正确的准入决定。其他入口需要同样完成复验；经 `103dbfc` 与 `fc75ad0` 两批优化后，普通 lexical `plan_available` 已在 17 个有效形状上于 P 核（17/17 胜 Highway、17/17 胜 Fearless）与 E 核（16/17 胜 Highway、17/17 胜 Fearless）全面领先，仅非法 `0:1:32` 空宽和 E 核单点 `129:32:1024`（`0.986×`）略低于 `1.0×`。

x86-64 LLVM AVX2 + POPCNT 的公共字节 `countIf` 已完成两核同 ELF 对照。在选定实现后加入的 ICUZ README 上，相对最快 Highway 为 1.436–1.594×。ICUZ 32 KiB 公开计数达到固定 32 字节循环的 2.311–2.318×，完整排序键与排序元素的区间均跨过持平。 [x86 计数与 ICUZ 复验](evidence/count_bytes_x86.md)

短输入优化在 61,040 个 ICUZ 显示名称上达到 `cfe383e` 的 1.144–1.150×、最快 Highway 的 2.472–2.526×。2 字节公开计数达到旧版的 1.818–1.829×。该版本的 129 字节单行比旧版慢约 7%，Clang 对照在部分 1023 字节输入上领先。 [短计数、显示名称与完整排序复验](evidence/count_bytes_short.md)

中段优化后，129 字节直接复测达到 `cfe383e` 的 1.201–1.250×。1023 字节自然布局达到最快 Highway 的 1.202–1.337×，1,214 条独立文档行达到 `8375a4e` 的 1.081–1.132×。64 字节对齐的 384 字节输入仅为 `8375a4e` 的 0.878–0.880×。ICUZ 公开计数的 511–513 字节在 CPU 8 两轮测量中方向相反，完整排序元素的区间均跨过持平。[中段双核、偏移与 ICUZ 复验](evidence/count_bytes_medium.md)

完整的 128 字节批次现在可直接归约。对齐的 384 字节为 `b7f9c3f` 的 1.147–1.172×，与更早的 `8375a4e` 直接比较，两核为 1.000× 和 1.058×。在同一条 384 字节真实文档行上，ICUZ 公开计数在 64 字节对齐时两核均为 1.372×，起始地址偏移 1 字节时为 0.954× 和 0.965×。完整排序仍缺少可复现的端到端提升。[完整批次、Rust 文档留出与 ICUZ 公开调用](evidence/count_bytes_groups.md)

普通中段改为按一对向量和一个单独向量收尾。偏移 1 的 ICUZ 384、385、512 字节公开计数为 `22f0013` 的 1.046–1.053×，257 字节首轮为 0.947–0.951×，同 ELF 再测在 CPU 6 为 0.947×、CPU 8 为 1.051×。384 字节与更早的 `b7f9c3f` 直接比较，两核为 0.981× 和 1.000×。i9-13900K 上的七组有效 UTF-8 文档计数达到 simdutf v9.6.0 直接 Haswell 实现的 1.142–2.777×，独立 Vue 中文文档为 1.543–2.815×。其他微架构、很长的字符串及完整排序仍需各自的证据。[逐行地址控制、simdutf 与真实 ICUZ 复验](evidence/count_bytes_edges.md)

257–320 字节现在直接计数前八个向量。自然布局的 64 个长度等权为 `35eb341` 的 1.149–1.156×，193–256 字节为 0.937–0.959×。ICUZ 的 257 字节偏移 1 公开计数在 CPU 6 / 8 为 1.305 / 1.200×，直接对历史 `22f0013` 为 1.232 / 1.233×。ECharts 中文留出集在两核、双编译器的自然布局上为上一版的 1.202–1.215×。完整排序元素的单独冷调用会暴露固定 ICUZ 快照的根表初始化顺序差异，现已分别审计冷输出和已初始化输出。[所有尾长、专用库与冷/热完整消费收据](evidence/count_bytes_first256.md)

## 原语成本与后续平台扩展

参考 Fearless 的原语扩充已包括精确查表、高位乘法、无溢出平均值、取偶数舍入、饱和浮点转换、PSHUFB/TBL、packed 整数，以及 PMULL/PCLMUL/CRC、DotProd 和实际 lane 的 SVE/RVV 切片内核，见 [intrinsics.md](intrinsics.md)。AArch64 LLVM 的 32/64-byte 全宽查表已有多寄存器 TBL 和真实 PNG 索引展开对照。AVX2 的全宽查表和三通道写入在两份缓存内重放达到最快 Highway 对照的 1.27–1.34×。显式 32 位 AVX2 掩码 gather 已在预制词表上验证短行 RGB 展开，并在 i9-13900K 上测量整次 PNG 解码。其他微架构待测。VBMI 已完成 VL 两种配置的最终 ISA 审计，目标执行和硬件吞吐待测。16 字节压缩可显式选择 NEON 路径，通用筛选保留现有实现。16 位 8/16-lane AVX2 `compress`/`compressStore`/`expand`/`expandLoad` 已全部矢量快路径化并在 56/56 组合全面超越 Highway（见 [compact_expand_word_avx2.md](evidence/compact_expand_word_avx2.md)）；通用宽度 `compress`/`compressStore`/`expand`/`expandLoad` 已用目标无关的置换网络收口（280 内核四核 GM：v3 1.874x / v2 2.027x / baseline 1.513x，且**所有机器码变化的单元无一变慢**，见 [compact_generic_width_x86.md](evidence/compact_generic_width_x86.md)）；SSE2-only 档位的 N=8 展开、8 字节元素展开与 N=1 仍保留逐 lane，`scatter`、部分 64-bit 高位乘法仍有逐 lane 路径；`gather` 已补 `Block.gatherAvx2` 显式 `VPGATHER` 入口（32 位 4/8 lane、64 位 2/4 lane，P 核 8 lane 32 位 2.83–2.99×、64 位 4 lane 1.50–1.83×），但 Gracemont E 核全线亏损（8 lane 32 位 0.67–0.72×、64 位 2 lane 0.26×，四核合计 0.985×），故不进入通用 `Block.gather` 默认路径，仅由 `gather_avx2_supported` 编译期判定后 opt-in，见 [gather_x86.md](evidence/gather_x86.md)。[NEON 调色板](evidence/palette_lookup.md) · [AVX2 查表](evidence/palette_lookup_x86.md) · [AVX2 RGB 展开](evidence/avx2_rgb_store.md) · [AVX2 短行](evidence/avx2_rgb_gather.md) · [字节压缩](evidence/byte_filter.md)

8、16、32 个字节 lane 的 AVX2 展开在 i9-13900K 上已与 Highway 比较完整寄存器、精确读取和 nullable 列恢复。全空掩码仍有 Highway 领先的输入，其他微架构及整次列解码待测。后续 16/32-lane 寄存器路径已对标预存位图和实际向量比较。[精确字节展开](evidence/expand_load_avx2.md) · [寄存器展开](evidence/expand_register_x86.md)

8 个 32 位 lane 的 AVX2 精确前缀展开在两列 cuDF Parquet 日期值上达到旧 Zev 的 2.031–2.301×。相对更快的 Highway 掩码加载为 0.993–1.015×。精确窗口路径在 QEMU 8.2.2 的页末通过。完整 Arrow-rs 读取相对同轮较快的原标量对照达到 1.036–1.073×，同数据的 PLAIN 控制达到 1.049–1.101×。 [32 位列恢复、边界与完整读取](evidence/expand_load_dword_avx2.md)

首窗口复用后，进一步采用单表 2 KiB `VPMOVSXBD` + 页边守卫 `VPMASKMOVD` + `VPBLENDD $0x80` + `VPERMD` 消除了 `count < 4` 分支误预测：4,096 块 50% 随机位图在 P 核已由 0.591× 翻正并领先 Highway `MaskedLoad+Expand`（1.003–1.188×，无节流进程 1.158–1.188×），E 核升至 2.123–2.126×，真实 cuDF 在 P/E 核分别达到最快 Highway 的 1.113–1.299× 与 1.741–1.883×（P 核纯全空 `density-0` 仍有 0.834× 负例）；真机及 QEMU 8.2.2 21/21 保护页全通过。 [首窗口复验](evidence/expand_load_dword_fill.md) · [单表 VPMASKMOVD 复验](evidence/expand_load_dword_maskload.md)

后续通过 4-lane `Mask.Of(D)` 整字节 SROA 写（`Mask.wrap`/`fromBits`，100% 保持公开 `.lanes` ABI 与可变性）与 64B 对齐全宽直接控制表消除了 64 位 `movb -0x1(%rsp)` 栈写及 32/64 位 Port 5 `VPMOVSXBD`：64 位 `register chicago`/`4096-4` 在 P 核已从 `0.791–0.799×` 翻正至 **1.545–1.682×** Highway（E 核 **3.61–3.63×**），`f64/i64/u64` 谓词全面领先（P 核 **1.19–1.79×**，E 核 **1.80–3.30×**）；32 位无分支直接表将 `bitmap` 升至 **1.33–1.35×**（P 核）/ **2.21×**（E 核），`f32_lt` 翻正至 **1.004×**，`u32_lt`/`i32_lt` 在 P 核缩窄至 **0.993–0.999×** / **0.984–0.985×**（E 核 **1.204–1.210×**）。 [32 位分层计时](evidence/expand_register_dword_avx2.md) · [64 位公共入口](evidence/expand_qword_avx2.md) · [SROA 与直接表复验](evidence/expand_register_sroa_direct.md)

`expandBitmapInto` 提供带位偏移的整段原地和独立输出展开，32 位 AVX2 路径复用完整密集前缀内的尾部窗口。131,075 行半密度原地形状达到最快 Highway 对照的 1.406–1.491×。Arrow-rs 的 80,000 行完整 PLAIN 读取为旧桥接的 1.022–1.079×。P 核的百万行随机输入、Arrow C++ 的百万行连续段仍有差距。 [整段展开与完整读取](evidence/expand_bitmap_into.md)

64 位置位校验使 131,075 行半密度原地形状达到 `bfb2d8b` 的 1.176–1.302×、最快 Highway 的 1.735–1.851×。百万行连续段原地吞吐与 Arrow C++ 接近。 [置位数与链接顺序复验](evidence/expand_bitmap_word_count.md)

64 位整段路径每次直接消费四位掩码。百万行半密度原地输入相对较快 Highway 为 2.422–2.569×，连续段与 Arrow C++ 接近。原生 Chicago DOUBLE 完整读取相对旧版为 1.156–1.394×，80,000 行 DOUBLE 和 INT64 双列 PLAIN 为 1.692–2.283×。 [64 位整段与原生读取](evidence/expand_bitmap_qword.md)

`compressBitmapInto` 支持独立目标和同起点原地写入，检查完成后仅更新选中值前缀。Chicago DOUBLE 完整 Parquet 写入为 Arrow C++ 压缩对照的 1.152–1.195×，80,000 行 INT32 写入为 1.203–1.268×。后续通过 32B 对齐消除逆向跨缓存行写悬崖（`bitmap_expand_dwords.zig`）与严格界内两行预取，32 位百万行半密度随机在 P 核已全面超越最快实测 Highway（压缩 1.103–1.279×，展开 1.231–1.434×）；E 核 `expand m1048579-runs disjoint` 仍有 0.963–0.967× 负例。 [整段压缩与完整写入](evidence/compress_bitmap_into.md) · [32 位位图对齐与预取](evidence/bitmap32_aligned_prefetch.md)

对于已知插入位置的单字节换行，i9-13900K 上的 64 列完整编码在两核均快于 simdutf v9.6.0 Haswell。该寄存器路径的 76 列在 CPU 6 上由原生实现领先约 1%。直接写出 N+1 字节后，完整 PNG 的 75/76 列在两核达到原生的 1.061–1.071×。196 字节短输入和部分随机原语仍有差距。[寄存器插入](evidence/position_insert.md) · [直接写入](evidence/insertion_store.md)

当 8/16-lane 短块的位置可以证明只取两个端点时，写入原语达到上一版的 1.037–1.135×。完整 Westmere 编码相对 simdutf 原生达到 1.025–1.036×，与使用上一版 Zev 的同一编码器接近。 [短块端点与完整编码](evidence/insertion_store_endpoints.md)

本批新增精确交错布局、向量网络及 NEON 128/64-bit 结构访存；RGBA 示例通过真实库比较选择四向量预加载与字节排列，见 [interleaved.md](evidence/interleaved.md)。x86-64 三档位的 `swapRgba`、`swapRgb` 与 `stereo` 公开布局消费已补齐同契约 Highway / `fearless_simd` 六臂四核实测并全面领先（`x86_64_v3` 四核总 GM **1.608× HEAD / 1.366× bestHW / 1.307× Fearless**，`x86_64_v2` **1.352× / 1.335×**，`baseline` **1.881× / 1.252×**，见 [layout_consumers_x86.md](evidence/layout_consumers_x86.md)）；通用尾部、宽逻辑向量及 8 通道仍需更多真实工程集成成本证据。交错存储的 2/3/4 通道收窄饱和（含新增 `narrow3_x86.zig` 三通道 `RGB8`/`RGB16` 融合）与 `storeU24Le`（含新增纯 SSE2 XMM 位打包 `u24_x86.zig`）已完成同契约 Highway（Clang-21/GCC-13）与 Fearless SIMD 六臂同 ELF 对照：`x86_64_v3` 四核 GM 达 **1.1693× HEAD / 1.4504× bestHW（160/160 全胜）/ 1.7086× Fearless（160/160 全胜）**，`x86_64_v2` 达 **1.0595× bestHW / 1.5021× Fearless**，`baseline` 达 **1.1838× HEAD / 1.1776× bestHW / 1.6069× Fearless**，四档位 271 叶子 + 19 行核真实 `iced_x86` ISA 审计与 QEMU 保护页全通过，见 [interleaved_narrow_sat_x86.md](evidence/interleaved_narrow_sat_x86.md) 与 [interleaved_narrow_contract_x86.md](evidence/interleaved_narrow_contract_x86.md)。Linux 的新增交错步骤已通过；起初 Wasm Debug 超出校验器的局部变量限制，修正后两种模块各 33 项本机实际执行通过，远端需按同版本复核。

AVX2 的 RGB8/RGB16 解交错读取在 640–3840 像素行分别达到 Highway 的 1.063–1.146× 和 1.117–1.309×。更大工作集非对齐用例经 Raptor Cove PMU 与 15+ 组对照确证为少 24% uops 引发的 Store Buffer / 目标平面 RFO 写分配权衡（单块无 `dst` 契约下无法不损 L1 行消除，明确保留负证据不改代码）。 [两核读取对照](evidence/rgb_load_x86.md) · [大工作集非对齐 PMU 负证据](evidence/rgb_load_x86_large_negative.md)

AVX2 的 16 像素 RGB8 路径在 16–17 像素用例达到 Highway 的 1.082–1.175×。隔离 imx JPEG 实验的完整编码几何平均为 0.993866× 和 0.997979×，若干亮度行出现退化。 [XMM 与 JPEG 两核对照](evidence/rgb_load_xmm.md)

Linux x86 拓扑探测失败后仅保留编译基线。[亲和性切换验证](evidence/thread_affinity.md)

imx 的隔离实验已在完整 PNG 解码中验证 `9357c77` 与 `c9b59bc`。全宽查表优化的预制表展开几何平均为 1.030451×，完整解码为 1.000161×。随后三通道写入的展开几何平均为 1.388244×，完整解码为 1.018704×。同一路径发现的 Debug LLVM intrinsic 调用故障已修复，完整 Debug 消费通过像素与索引校验。[imx 查表证据](evidence/imx_png_lookup.md) · [imx 写入证据](evidence/imx_png_rgb_store.md)

四通道饱和窄化写入已通过隔离 imx 的公共 i420 颜色转换复验，12 个目标的配对几何平均为 1.16929×。imx 后续独立复验的转换几何平均为 1.166502×，三张完整 AVIF 解码目标几何平均为 1.000112×，四条计时区间均跨过持平。[i420 证据](evidence/imx_avif_i420_store.md) · [完整解码](evidence/imx_avif_i420_decode.md)

imx 的短行 PNG gather 复验记录了十个目标的 1.854417× 行展开与 1.013111× 整次解码几何平均。8×383 整解为 0.965569×，需区分编译后的解码调度、调用边界与窄行查表成本。[gather 正负证据](evidence/imx_png_gather.md)

共享同一 ELF、解码调度和回调 ABI 后，同一 8×383 输入在原 CPU 6 的通用 gather 整解为 1.04111×，固定 8 gather 为 1.06571×。后续在 imx `83cc6291f` 的生产路径中，替换公共 U24 写入的四个目标整解几何平均为 0.999390×。同一生产上下文的隔离对照中，固定 8 相对通用 U24 的两个核的整解为 1.008752× 和 1.014435×。相对 `word` 的整解分别为 0.945591× 和 1.083289×。 [早期同制品对照](evidence/imx_png_gather_same_elf.md) · [生产 U24 复验](evidence/imx_png_u24.md)

x86 LLVM AVX2+POPCNT 的 `compressStore` 和字节 `filterInto` 已在 8/16/32 lane 实际验证。固定 Vort 输入的 ASCII 空白筛选相对最快 Highway 对照达到 1.46–2.27×，最短前缀与全满、全空输入仍有差距。[字节筛选对照](evidence/byte_filter_x86.md)

8 个 32 位 lane 的 `Block.compress`/`compressStore` 与 4-lane 64 位 `compressMaskAvx2`/`compressStoreMaskAvx2` 已按严格 8 字节可读 `uint64_t` `LoadMaskBits` 同契约在四核正反双链接同 ELF 复测并完成两路优化（32 位寄存器压缩全宽 64B 对齐表去 `VPMOVSXBD`/屏障；64 位 `storeImpl` 精简为 `count >= 3` 两路重叠 `vmovups+vextractf128`/`vmovlps+vmovhps`）：64 位冻结三列真实 Parquet（`chicago`/`cudf_fraction`/`cudf_time`）48/48 单元全部超越最快 Clang/GCC Highway（GM **1.5887×**，0/48 落后）；32 位严格契约 544 单元 GM 达 **1.5277×**（仅 CPU 6 `i32 reg pred n=4096` 残余 6/544 单元 `0.890–0.906×`）。 [历史复审限制](evidence/compress_dword_avx2.md) · [真实列冻结输入](evidence/compress_qword_avx2/real-columns.md) · [严格同契约实测与优化](evidence/compress_wide_qword_contract.md)

AVX2 余段已去除实测尾循环的布尔栈写。同口径复测中 15 和 31 字节前缀达到最快 Highway 的 1.0860× 和 1.1684×，7 字节与部分单字节余段仍需验证新的候选。[余段复验](evidence/byte_filter_tails.md)

AVX2 字节筛选已加入 128 字节批处理和全选块的容量边界直接复制。两核全保留相对旧 Zev 达到 1.491–1.514×，全丢弃达到 1.192–1.214×。相对匹配批处理的最快 Highway，全保留为 0.967–0.983×，全丢弃为 1.154–1.164×。 [批处理复验](evidence/byte_filter_batches.md)

AVX2 的 2–7 字节筛选通过重叠加载一次计算谓词。4–7 字节容量为一且命中较晚时达到最快 Highway 的 1.347–1.457×，足容量混合为 1.126–1.183×。33/65 字节仍由 Highway 领先。 [两核与容量对照](evidence/byte_filter_short_masks.md) · [历史短尾数据](evidence/byte_filter_short.md)

后续通过 `Block.lt`/`gt` 无符号偏移比较、批边界平衡树、32/64B 无循环快路径及外置混合循环（拆出 `src/ops/filter_bytes_x86.zig`），`all_128`（1.140–1.399×）、`all_129`（1.282–1.294×）、`drop_batch_tail_hit`（1.222–1.263×）、`prefix_33`（1.455–1.502×）与 `prefix_65`（1.434–1.808×）已全面超越 Clang/GCC Highway；全 92 用例几何平均达 Clang Highway 的 1.188–1.189×、GCC Highway 的 1.545–1.547×（92/92 胜出）。随后拆出 `src/ops/filter_bytes_short_x86.zig`（351 行，`filter_bytes_x86.zig` 精简至 387 行），以 GPR 双字广播、128B 重叠受限前缀、零 `PDEP` 8 字节组查表、`>=2 KiB` 64B 对齐及 272B L1D 栈暂存批量压缩将上述三处缺口在四核与 P 核全部翻正（对三变体最快 `bestClangHW`：`short_limited_4..7` 四核 **1.154–1.180×** / P 核 **1.191–1.250×**、`limited_v1` **1.715× / 1.872×**、`none_kept` **1.044× / 1.096×**，64 KiB 5%/50% 达 **3.97×/2.31× HEAD** 与 **2.05×/2.40× bestClangHW**；`vort92` 四核总 GM **1.2534× bestClangHW / 1.5842× bestGccHW / 1.6110× Fearless**，`matrix` 227 项 **1.2947× / 1.5959× / 1.7199×**；仅 `drop_batch_tail_hit_zero`、`all_255_capacity_191` 及流式续传极小容量 `n15_c1` 单点略低于三变体专配实现）。 [批边界两核对照](evidence/byte_filter_batch_tail.md) · [批边界与短输入复验](evidence/byte_filter_batch_boundaries.md) · [短尾受限容量与 L1D 暂存压缩](evidence/byte_filter_short_staged_x86.md)

SVE2、Windows runtime/PE 最终 ISA、其他 OS 的 RVV 和依赖固定 VL 的专用计划属于继续扩展的能力。设计 §5.2 明确首版保留固定宽度、其他目标先用 direct；这些能力不能被列为首版缺失功能，也不能提前标为已支持。自动热插拔/亲和性监控不属于当前 API 的保证。

## 推进顺序

1. 补执行范围变化、迁移 I/O 与旧计划的针对性负例。
2. 完成同版本线程/native 发布矩阵，核对发布门禁使用的执行与 ISA 报告。
3. 让发布门禁聚合所需证据，更新平台状态，明确工具链拒绝的配置。
4. 验证真实消费场景并完成冻结 CRC/lexical 等负载复验；根据成本和调用方证据逐个替换原语后端，再决定性能 case 的顺序和 prefer_from。

保持原版 Zig 0.16.0；默认 planned 不因未经校准的额外档位而改变。
