# 目标设计实现与验收清单

本清单追踪 [design.md](design.md) 的完整目标。通过编译、真实执行、指令审计和性能校准是独立证据；未执行的目标不能计为通过。只有下列要求全部有相应证据，库才完成目标设计。

当前差距与推进顺序集中列于 [current_gaps.md](current_gaps.md)，区分验收缺口、原语成本和首版之后的平台扩展。

在 `7d01dea` 之后，新增内聚模块 `src/ops/tail_x86.zig`（411 行）并升级 `src/block.zig` 与 `src/mask.zig`，彻底消除 `Block.Tail`（`loadOr`/`store`/`active`）强制 32B 栈对齐、`vzeroupper` 与 `memcpy` 外调以及 `Mask.first` 的 21–32 指令水平 `vpminub` 归约树（无 BMI 档位显式 `bsfl`/`bsfq` 零 `tzcnt` 泄露，`x86_64_v3` 用 `tzcnt`，精确 2 的幂重叠读写天然无页边越界且零 `VPMASKMOV` 风险）。四核双序同 ELF 13,440 行原始样本（12 份 CSV / 224 单元，`AA GM=1.0002`, `med=1.0000`, `[0.9926, 1.0089]`）独立重算：全 224 单元总几何均值 **3.488× HEAD / 1.283× 最快 Highway**——`tail_loador` **6.13× / 1.52×**、`tail_store` **4.56× / 1.47×**、`tail_active_sel` **2.62× / 1.15×**、`chunks_stream` **1.74× / 1.14×**、`mask_first` **2.01× HEAD / 0.96× HW\***（P 核 `1.01×`，保留 E 核 `0.91×` 负例）。主工作区多档单测、QEMU 8.2.2 Haswell 三档 42/42 保护页（含 `PROT_READ` 只读后缀）及四档位严格 ISA 审计（零 `call`、非 BMI 档位 `tzcnt=0`）全通过，见 [x86 精确尾部与 Mask.first 优化证据](evidence/tail_mask_x86.md)。

在 `c2e3d4d` 之后，新增内聚模块 `src/ops/transform_x86.zig`（639 行，配合 `src/memory.zig` 在 ReleaseFast 消除残余别名比较与 `src/algorithms.zig` 分派），实现全部 10 种元素类型的 SSE2/AVX2 切片变换 `z.map`/`z.zip`（零帧指针收缩短路径、无 STLF 16B 以下真实通道读写器、原位别名安全的 `safe_end` 预载重叠尾向量与 L1D 外 64B 流式步进）。四核双序同 ELF 783,840 行原始样本（12 份 CSV）独立重算：分离模式（`AA GM=1.0003`, `med=1.0000`）总几何均值 **1.387× HEAD** / **1.208× 最快 Highway**（P `1.137×` / E `1.283×`）/ **1.549× Fearless**；原位模式（`AA GM=1.0012`, `med=1.0000`）总几何均值 **1.177× HEAD** / **1.265× 最快 Highway**（P `1.244×` / E `1.287×`）/ **1.251× Fearless**，全 12 个内核在分离与原位全部超越最快 Highway 与 Fearless。主工作区多档单测、QEMU 8.2.2 Haswell 三档 40/40 保护页（含 `PROT_READ` 只读后缀）及四档位严格 ISA 审计全通过，见 [x86 切片变换 map/zip 证据](evidence/map_zip_x86.md)。

在 `3984813` 之后，拆出内聚模块 `src/ops/convert_x86.zig`（439 行，`numeric_x86.zig` 精简至 196 行）并扩展 `src/ops/bits_x86.zig`（+95 行），全面向量化 x86-64 `floatToIntSat`（纯 AVX2 单移位 64 位 `f64/f32 -> i64/u64` 及全窄目标 `u8/i8/u16/i16`，`f32x8 -> u64` 指令 `104→28`）、精确 64 位 `intToFloat`（5 指令偏置指数 `i64/u64 -> f64` 与 round-to-odd 零双舍入 `u64 -> f32`）及浮指提取 `clz(u32/u64)`/`ctz(u32)`；全 4 档 CPU 穷举验证全部 $2^{32}$ `u32`/`f32`/`hi32` 与全指数 `f64` 均 0 失配。四核双序同 ELF 132,480 行原始样本（`AA GM=1.0020`, `med=1.0002`）独立重算：19 项优化总几何均值 **2.225× HEAD**（P **2.335×** / E **2.121×**）与 **1.541× 最快 Highway**（P **1.569×** / E **1.513×**，`f64->u8/u16` 达 `4.76–4.92×` HEAD / `2.14–2.22×` HW\*，`f32->u64` `3.57× / 1.62×`，`clz_u32/u64` `2.36×/1.82×`），4 项保留对照组维持 `1.000× HEAD / 1.636× bestHW`。主工作区全量单测、QEMU `qemu64`/`Nehalem`/`Haswell`（含 Haswell 38/38 保护页）及四档位严格 ISA 审计全通过，见 [x86 向量转换与位计数原语证据](evidence/convert_clz_x86.md)。

在 `184022a` 之后，新增内聚模块 `src/interleaved/x86_avx2.zig`（602 行）与 `src/interleaved/x86_sse.zig`（530 行）彻底修复 LLVM 21 对 2/3/4/8 通道 `Block.loadInterleaved`/`storeInterleaved` 递归 `@shuffle` 的严重栈标量化爆炸（`x86_64_v3` 96 个循环核总指令由 `11,711 → 3,530`、栈写核数 `38 → 0`，`load_c4_u8` `530→41` 指令、`load/store_c8_u8` `1054/1056 → 80/71` 指令，完整保留既有 RGB3/narrow-sat/U24 路径）。四核双序同 ELF 194,400 行原始样本（`AA GM=1.0010`, `med=1.0000`）独立重算：576 单元对 HEAD 总几何均值 **2.141×**（P **2.387×** / E **1.920×**，`c2` 1.963×、`c3` 1.436×、`c4` 1.976×、`c8` 3.771× 最高 `17.26×`）；432 单元对 Pinned Clang-21/GCC-13 Highway 最快 `bestHW` 总几何均值 **1.115×**（P **1.135×** / E **1.096×**，`c2` 1.132×、`c3` 1.087×、`c4` 1.128×，最高 `2.16×`）。主工作区全量单测、QEMU 8.2.2 Haswell 三档 38/38 保护页及四档位严格 ISA 审计（`v3`/`avx2+popcnt` 零栈搬移、零未声明特征泄露）全通过，见 [x86 交错读写转置重构证据](evidence/interleaved_x86_transpose.md)。

在 `328098c` 之后，新增内聚模块 `src/reduce/wrapping_x86.zig`（359 行）覆盖全部 8 种整数类型（`u8/i8/u16/i16/u32/i32/u64/i64`）的 SSE2/AVX2 同宽取模求和 `sumOrderedAs`/`sumTreeAs(T, T, ..., .wrapping)`：4 物理位宽共用核、零入口 `pushq %rbp` 短/中路径（`sumTiny7` / SWAR / 128 位重叠掩码 / 纯叶子无循环 `sumVecMed`）与对齐 8 向量（256B AVX2 / 128B SSE2）基址指针主循环 `sumVecLong`。四核双序同 ELF 80,640 行原始样本（52 份 CSV）独立重算：AVX2 非对齐（`AA GM=1.0034`）总几何均值 **1.49×** HEAD / **1.53×** 最快 Clang-21/GCC-13 Highway（Fearless `1.52–1.86×`），对齐（`AA GM=1.0015`）达 **1.39×** HEAD / **1.43×** 最快 Highway（Fearless `1.51–1.84×`）；全 8 有符号对照达 **1.50×/1.53×**，`baseline` SSE2 达 **1.34–1.37× / 1.31–1.34×**，`x86_64_v2` 达 **1.29–1.33× / 1.34–1.36×**。主工作区全量单测、QEMU 8.2.2 Haswell 三档 37/37 保护页及四档位严格 ISA 审计全通过，见 [全 8 整数类型同宽取模求和证据](evidence/wrapping_same_x86.md)。

在 `8eba8b7` 之后，新增内聚模块 `src/ops/bits_x86.zig` 并补齐 128 位 4×32（`u32/i32/f32`）与 2×64（`u64/i64/f64`）无分支 `vpshufb`/`vpmaskmov` 压缩展开（含 4 KiB 页边守卫与 `D.N == 2` 子字节 Mask SROA）、单指令 `vpmaddwd`/`vpmaddubsw` `pairwiseWideningAdd`、统一标量计数动态 `shift`/`rotate` 及 `mulHighBytes`（保留实测 E 核领先 Highway `1.58–2.32×` 的 `u64`/`i64` GPR `mulHigh` 负证据不改）。四核双序同 ELF 38,400 行原始样本（P `AA GM=1.0039`, E `1.0129`）32 项总几何均值达 HEAD **2.383×** / 最快 Clang-21/GCC-13 Highway **1.227×**（128 位压缩展开 P/E **3.67×/4.04×** HEAD、**1.21×/1.37×** HW\*；`pairwiseWideningAdd` **2.39×/1.50×** HEAD、**1.55×/1.31×** HW\*；动态移位循环移位 **1.95×/2.91×** HEAD、**1.09×/1.08×** HW\*）。全量单测、QEMU 8.2.2 Haswell 三档 36/36 保护页（含只读后缀）及四档位严格 ISA 审计全通过，见 [128 位压缩展开与位操作原语证据](evidence/bitops_wide128_x86.md)。

在 `e4f76de` 之后，新增内聚模块 `src/reduce/saturating_x86.zig` 与 `src/reduce/saturating_x86_wide.zig`（并升级 `src/reduce/saturating.zig` 与 `src/reduce.zig`），将全部 10 对无符号整数 `(T, Acc)` 的 `sumOrderedAs`/`sumTreeAs(..., .saturating)` 全面向量化（`u8/u16` 4 路 `vpsadbw`/`vpmaddubsw`/`vpmaddwd`，`u32->u32` 余量反演 `vpminud+vpsubd`，`u32->u64` 奇偶拆分，`u64->u64` 符号偏置 `vpaddq+vpcmpgtq+vpor` + 指数退避边界饱和早退；严格保留有符号转无符号 `@intCast` 标量路径并新增负例编译校验）。四核正反双链接 102,400 行原始样本（`nonsat AA GM=1.0007`, `sat AA GM=1.0014`）显示全 10/10 对在全部四核超越 HEAD 与最强 Clang-21/GCC-13 Highway：非饱和全扫 4 核总几何均值 **2.85×** HEAD / **1.42×** 最快 Highway，饱和分布达 **3.65×** HEAD / **1.86×** 最快 Highway（65k 达 `36–765×`）。全量单测、QEMU 8.2.2 Haswell 三档 33/33 保护页及四档位严格 ISA 审计全通过，见 [全 10 对无符号饱和求和证据](evidence/saturating_sum_x86.md)。

在 `29bc42f` 之后，新增内聚模块 `src/reduce/minmax_x86.zig`（并将 `src/reduce.zig` 精简至 247 行）实现全部 8 种整数类型（`u8/i8/u16/i16/u32/i32/u64/i64`）的 SSE2/SSE4.2/AVX2 `z.minMaxInt`：64 位采用符号位偏置循环不变量 + 2×2 成对淘汰赛 + 纯整数域位选择（零 `vblendvpd`），8/16/32 位采用叶子出参 ABI、立即数洗牌树短路径及 4 累加器成对 256B 主循环 + 严格界内 L2 预取（SSE2 基线为 `i8`/`u16`/`u32` 启用符号偏置原生 `pmin`/`pmax` 与 4 路 GPR 64 位淘汰赛）。四核双链接 393,984 行 AVX2 原始样本（`AA med=1.0000`, `GM=1.0000`）全部 8 类型大幅领先 HEAD（P/E 核 `1.40–3.00×`）、单趟 Clang-21/GCC-13 Highway（`hwyC` `1.04–1.74×`、`hwyG` `1.17–2.10×`，64 位对单点最快 `bestHW` 达 `1.18–1.65×`，`len=65536` 全类型 `1.27–1.51×` `hwyC`）及 Fearless（`1.15–1.54×`），保留 P 核 `u32`/`i32` 中长 `len=33..65`（`bestHW/c` 几何均值 `0.98×`/`0.96×`）负例。全量单测、QEMU 8.2.2 Haswell 三档保护页（含 32 KiB 预取边界）及四档位严格 ISA 审计全通过，见 [全 8 整数类型 x86 minMaxInt 证据](evidence/minmax_x86.md)。

在 `abe3df6` 之后，新增内聚模块 `src/ops/count_wide_x86.zig` 补齐全部 8 种 16/32/64 位类型（`u16/i16/u32/i32/f32/u64/i64/f64`）的 4 路向量 lane 累加（`vpsubw`/`vpsubd`/`vpsubq`）AVX2+POPCNT 与 16 位 SSE2 `z.countIf`（配零 `vpermq` 短/中长度精确界内打包、32B 对齐序言及无溢出冷尾刷出）。四核正反双序同 ELF 803,520 行原始样本（1,728 单元，`AA med=1.0000` / `GM=1.0001`）全面领先 HEAD（`1.35–1.77×`，`1,716/1,728` 达标）、4 路最快 Clang-21/GCC-13 Highway（`u16 1.34×`、`i16 1.36×`、`32-bit 1.16×`、`64-bit 1.12–1.17×`，非对齐 `>=64` 达 `1.06–1.56×`）及 Fearless SIMD（`1.57–2.01×`，`1,296/1,296`）。全量单测、QEMU 8.2.2 Haswell 31/31 保护页（含 `>524,160` 16 位跨刷出边界）与四档位严格 ISA 审计全通过，见 [16/32/64 位多宽度 countIf 证据](evidence/count_wide_x86.md)。

在 `1e4f688` 之后，新增内聚模块 `src/bitmap_compress_narrow.zig` 与 `src/bitmap_expand_narrow.zig`（配套 `bitmap_window.countShort` 与 `expand_x86.suffixControlBytes16`），补齐 8/16 位（`u8`/`i8`/`u16`/`i16`）AVX2+POPCNT 批量前向压缩与逆向展开。四核正反双链接 1,520,640 行原始样本（320 单元，`AA GM=0.9955`，对 HEAD 退化 `0/320`）：`compress u8` **4.710×** HEAD / **1.392×** 最快 Highway、`compress u16` **4.777×** / **1.928×**、`expand u8` **3.293×** / **1.525×**、`expand u16` **2.211×** / **1.893×**。真机与 `qemu-x86_64-static -cpu Haswell` 29/29 保护页测试及四档位严格 ISA 审计全通过，见 [8/16 位批量位图压缩与展开证据](evidence/bitmap_narrow_x86.md)。

在 `5904435` 之后，新增内聚模块 `src/ops/filter_wide_x86.zig` 实现全部 8 种 16/32/64 位类型（`u16/i16/u32/i32/f32/u64/i64/f64`）的严格精确前缀 AVX2+POPCNT `z.filterInto`（4 向量全保/全丢前缀 + 高密度前瞻非掩码 `VMOVDQU` + 低密度 4K 别名守卫 L1D 暂存）。四核 451,200 行原始样本（376 例/核，`AA GM=0.9975–1.0002`）总几何均值 P 核 **2.21–2.23×** HEAD / **1.40–1.42×** 最快 Highway、E 核 **2.07×** HEAD / **1.41×** 最快 Highway（批量混合 `u16/i16` 达 **6.00–6.23×** P / **3.64–3.73×** E、`u32/i32/f32` **1.19–1.26×** P / **1.66–1.84×** E、`u64/i64/f64` **1.24–1.28×** P / **1.44–1.55×** E）。真机与 `qemu-x86_64-static -cpu Haswell` 27/27 保护页测试及四档位严格 ISA 审计全通过，见 [16/32/64 位多宽度 filterInto 证据](evidence/filter_wide_x86.md)。

在 `61dee89` 之后，新增严格逐位等价零分配 SIMD 成对树浮点求和 `src/reduce/float_tree.zig`（2 的幂块显式 `vshufps`/`vshufpd` + 64 槽二进制进位栈，0-ULP 逐位等价于原递归树，`sumTree(f32)` P/E 核提速 **6.5–8.5×** / **4.2–5.3×** 并领先同契约 Highway **1.14–1.41×**、`sumTree(f64)` **3.8–4.1×** 并领先 **1.00–1.50×**），并升级 `wrapping_bytes_x86.zig`/`wrapping_widen.zig` 实现全部 18 对合法宽化取模整数求和（`i8->i32/i64` **11–20.7×**、`u16->u64` **2.2–3.7×** 且领先 Highway **1.23–1.86×**、`i16->i32/i64` **5.6–11.1×**、`u32->u64` **1.8–3.0×** 且领先 Highway **1.05–1.48×**、`i32->i64` **1.6–2.6×**）。四核 115,200 行原始 CSV（`AA med=1.0000`）、全量单测及 `baseline`/`v2`/`v3` 严格 ISA 审计全通过，见 [浮点成对树与宽化取模求和证据](evidence/sumtree_widening_x86.md)。

在 `2625419` 之后，补齐无分支零栈 AVX2 字节寄存器 `Block.compress`（8/16/32-lane `u8`/`i8`，32-lane 由 160→33 指令，四核 14 项几何均值 **4.89×** HEAD / **2.37×** 最快 Highway，P 核 **2.72×** / E 核 **2.08×**）并拆出内聚模块 `src/ops/find_x86.zig` 实现全 10 类型 4 路展开 SSE2/AVX2 `z.findFirst`（167 非空用例四核几何均值 **1.57×** HEAD / **1.15×** 最快 Highway，`u8_eq` **1.42×** `memchr`）。真机与 `qemu-x86_64-static -cpu Haswell` 25/25 保护页测试及 `baseline`/`v2`/`avx2+popcnt`/`v3` 四档位严格 ISA 审计全通过，见 [字节寄存器压缩与 findFirst 证据](evidence/byte_compress_find_x86.md)。

在 `69e9725` 之后，新增内聚模块 `src/ops/compact_word_x86.zig` 与 `src/ops/expand_word_x86.zig`（配 `maskloadDwords128` 与 `Mask.count` 原生 `@popCount`），彻底取代 8/16-lane 16 位 `u16`/`i16` 的 `compress`/`compressStore`/`expand`/`expandLoad` 标量回退（16-lane 指令数由 215–244 降至 16–20）。四核正反链接 442,368 行原始样本（`AA GM=1.0000`）全部 **56/56**（及分顺序 **112/112**）组合超越最快 Clang-21/GCC-13 Highway：16-lane `compress` 达 **5.23–7.21×**（P）/ **2.26–4.66×**（E）、`compressStore` **5.29–7.67×**（P）/ **2.82–3.93×**（E）、`expand` **2.31–3.54×**（P）/ **1.62–3.89×**（E）、`expandLoad` **2.43–3.26×**（P）/ **1.92–2.85×**（E），8-lane 亦全面领先（`1.11–5.86×`）。真机与 `qemu-x86_64-static -cpu Haswell` 24/24 保护页测试及 `baseline`/`baseline+avx2+popcnt`/`v3` 严格 ISA 审计全通过，见 [16 位 AVX2 压缩与展开证据](evidence/compact_expand_word_avx2.md)。

在 `f5967ea` 之后，新增内聚模块 `src/ops/numeric_x86.zig` 并在 `src/ops/integer.zig`/`src/ops/numeric.zig`/`src/ops.zig` 接入严格特性门控的 SSE2/SSE4.1/AVX/AVX2 数值与整数原语快路径：`roundTiesEven`（`vroundps/pd $0x8` + 有序掩码保 sNaN，P/E 核 **5.5–6.9×**）、`averageCeil/Floor`（`vpavgb`/`vpavgw` 覆盖 `u8/u16/i8/i16`，`avgceil` **2.0–2.5×**，`avgfloor_i8x32` 领先 Highway **1.67–1.96×**）、`floatToIntSat`（`f32->i32/u32/u8/u16`、`f64->i32/u32/i64/u64`，`f32->u32x8` 领先 Highway **1.54–1.60×**，`f64->u64x4` 提速 **3.43×** 并领先 Highway **1.09–1.18×**）及零 `vblendv` 的 `minNumber`/`maxNumber`（保 `-0.0` 与规范 qNaN，P/E 核 **1.83–2.67×**）。全 22 项几何均值 P 核 **1.861×** / E 核 **2.134×**，`baseline`/`v2`/`v3` 严格 ISA 审计全通过，见 [x86 数值与整数原语证据](evidence/numeric_x86_primitives.md)。

在 `f209890` 之后，IEEE CRC-32 与 Castagnoli CRC-32C 拆出内聚模块 `bench/workloads/crc_sse42.zig` 与 `bench/workloads/crc_vpclmul.zig` 并补充 `src/intrinsics/x86.zig` 的 `carrylessMul256`/`crc32CWord64`/`crc32CDword`/`crc32CShort` 原语，在严格遵守全部档位 ISA 隔离的前提下完成三路升级：(1) `x86_pclmul`/AArch64 PMULL 升为 8 路 128 位折叠 + 纯向量 `foldTail128`/`barrettReduce128` 消除逐位尾循环（143B 提速 **13.2×**，超越强化 4 路 Highway **1.001–1.284×**）；(2) 纯 `x86_sse42` 改用 3 路并行 `crc32q` + 纯 SSE4.2 GF(2) 查表合并（零 PCLMUL 泄露，Vort 序列提速 **3.66–3.86×** 达 **41.9–42.5 GB/s**）；(3) 编译期条件 `avx2+vpclmulqdq` 启用 256 位 `VPCLMULQDQ`（IEEE 达 **76.6–86.4 GB/s**，**1.90–2.06×** 旧版），Castagnoli 叠加双端口 `VPCLMULQDQ + 3×crc32q` 混合核达 **93.0–96.1 GB/s**（P 核领先强化 256 位 Highway **1.15–1.18×**，E 核 **1.30–1.35×**）。工作区 `test-workloads`/`test-workloads-memory`/`test-workloads-audit`/`test-intrinsics`（Safe/Fast/native）与 AArch64 交叉构建全通过，见 [x86 CRC 并行与 VPCLMULQDQ 证据](evidence/crc_x86_vpclmul_parallel.md)。

在 `6151475` 之后，4-lane `Mask.Of(D)` 通过 `Mask.wrap` / `fromBits` 整字节写彻底解除 LLVM 21 SROA 阻塞并配合 64B 对齐直接控制表优化 64/32 位寄存器 `Block.expand`（`src/mask.zig`、`src/block.zig`、`src/ops/expand_qword_x86.zig`、`src/ops/expand_x86.zig`），100% 保留公开 `Mask.lanes` 内存布局、直接修改与 `comptime`/baseline 语义，零栈写且 `expandLoad` 逐指令不变。四核（6/12/18/20）原始 CSV 独立重算显示：64 位 `register chicago` / `4096-4` 在 P 核从 `0.791–0.799×` 翻正至 **1.545–1.682× Highway（1.95–3.62× 旧版）**、E 核 **3.61–3.63×**，`f64/i64/u64` 谓词全面达 **1.19–1.79×**（P 核）与 **1.80–3.30×**（E 核）；32 位寄存器展开在双链接顺序下 `bitmap` 升至 **1.33–1.35×**（P 核）/ **2.21×**（E 核），`f32_lt` 翻正至 **1.004×**，`u32_lt`/`i32_lt` 缩窄至 **0.993–0.999×** / **0.984–0.985×**（E 核全项 **1.204–1.210×**）；淘汰了在流式 92% 密度暴露 2.2× 分支误预测悬崖的 `bits==255` 分支候选。全量测试、QEMU 8.2.2 21/21 保护页、跨目标编译与严格 ISA 审计全通过，见 [寄存器展开与四通道 SROA 证据](evidence/expand_register_sroa_direct.md)。同期完成 AVX2 RGB8/RGB16 `loadInterleaved(3)` 大工作集非对齐用例的 Raptor Cove PMU 根因诊断与 15+ 组对照，确认在无 `dst`/无 `count` 单块契约下无法不伤 L1 行（1.07–1.34×）消除 Store Buffer/RFO 写分配瓶颈，记录明确负结论不改代码，见 [RGB 大工作集非对齐负证据](evidence/rgb_load_x86_large_negative.md)。

在 `78e1d57` 之后，32 位与 64 位 AVX2 块压缩完成严格 8B `LoadMaskBits` 同契约复测并合入两项优化：`src/ops/compact_wide_x86.zig::compressDwords` 增设 64B 对齐全宽控制表 `dword_controls_wide` 并去 `asm("")` 屏障（消除 Port 5 `VPMOVSXBD` 争用并释放 2× 循环展开），`src/ops/compact_qword_x86.zig` 64B 对齐表、去 `compressImpl` 屏障并将 `storeImpl` 精简为 `count >= 3` 两路重叠精确存储（`vmovups+vextractf128` / `vmovlps+vmovhps` 零 Port 5 跨越）。四核（CPU 6/12/18/20）正反双链接同 ELF 独立重算显示：64 位三列冻结真实 Parquet（`chicago -> cudf_fraction -> cudf_time`，48 单元，`AA GM = 1.0008`）从 16/48 落后 Highway 翻正为 **0/48 落后（`minHW/cand` GM `1.5887×`，48/48 全部胜过旧版，`head/cand` GM `1.1479×`）**；严格 8B 契约 32 位全量 544 单元（`AA GM = 0.9991`）`minHW/cand` GM 从 `1.4426×` 升至 **`1.5277×`**（仅 CPU 6 4K 别名 `i32 reg pred n=4096` 残余 6/544 单元 `0.890–0.906×`）。全量 ReleaseSafe/ReleaseFast/baseline、QEMU 8.2.2 21/21 保护页（含只读后缀）与严格 `v3`/`baseline` ISA 审计全通过，见 [32/64 位严格同契约块压缩证据](evidence/compress_wide_qword_contract.md)。

在 `9a352bd` 之后，AVX2 字节 `filterInto` 通过 `Block.lt`/`gt` 无符号比较符号偏移（`src/block.zig::useUnsignedBiasX86`）、批边界平衡树、32/64B 无循环快路径及外置混合循环完成优化，并将 x86 字节筛选拆出独立内聚模块 `src/ops/filter_bytes_x86.zig`（`src/algorithms.zig` 精简至 103 行）。四组同 ELF 92 用例独立重算（CPU 6/12 × Clang 21 / GCC 13 Highway，`AA = 1.0000×`，拆分后 `.text`/`.rodata` 逐字节一致）：全 92 用例几何平均达 Clang Highway 的 **1.188–1.189×**（HEAD 1.081×）、GCC Highway 的 **1.545–1.547×（92/92 全部 `>=1.0×`）**；此前全部目标缺口均翻正并大幅领先最快 Highway——`all_128` **1.140–1.399×**、`all_129` **1.282–1.294×**、`drop_batch_tail_hit` **1.222–1.263×**、`prefix_33` **1.455–1.502×**、`prefix_65` **1.434–1.808×**。保留 Clang ELF 64B DSB 对齐偏移导致的 `short_limited_4..7`（`0.766–0.817×`）及 `none_kept`/`limited_v1` 等负例，全量测试、双页边穷举保护页、跨目标编译与严格 `v3`/`baseline` ISA 审计全通过，见 [AVX2 字节筛选批边界证据](evidence/byte_filter_batch_boundaries.md)。

在 `21c6c99` 之后，32 位精确前缀展开 `Block(u32/i32/f32, .{ .fixed = 8 }).expandLoad`（`src/ops/expand_x86.zig::loadDwords` + `src/intrinsics/x86_avx2.zig::maskloadDwords`）改用单张 2 KiB 控制表 `dword_maskload_controls`（`.rodata` 零增长）同步驱动 `VPMASKMOVD` 与 `VPERMD`，通过 `@select` 生成 `VPBLENDD $0x80` 填充 lane 7，并以 4 KiB 页边守卫调用无外部符号冷函数 `loadDwordsPageEdge` 保障真机与 QEMU 8.2.2 (`-cpu max,enforce`) 页边安全。四核（P 核 6/12，E 核 18/20）双布局同 ELF 独立重算显示：**4,096 块 50% 随机位图在 P 核由 0.591–0.597× 全面翻正并超越 Highway `MaskedLoad+Expand` 至 1.003–1.188×（无节流进程 1.158–1.188×，相对旧版 1.61–1.71×）**，E 核达 **2.123–2.126×**，真实 cuDF 两列在 P 核升至 **1.113–1.299×**、E 核 **1.741–1.883×**；保留 P 核纯全空 `density-0`（HW 0.834×）与纯全满 `density-8`（旧版 0.835×，与 HW 持平 1.000×）等负例，`.text`/`.rodata` 逐字节核验、严格 `x86-64-v3` ISA、QEMU 8.2.2 全量 21/21 保护页与 `ReleaseSafe`/`ReleaseFast`/`baseline` 门禁全通过，见 [32 位单表 VPMASKMOVD 展开证据](evidence/expand_load_dword_maskload.md)。

在 `7df1e57` 之后，32 位整段位图压缩（`src/bitmap_compress.zig`）与展开（拆出内聚模块 `src/bitmap_expand_dwords.zig`）针对 P 核百万行半密度随机输入落后 Highway 的历史缺口完成根因修复：展开侧通过剥离 `0..7` 项实现逆向 32B 对齐写彻底消除 14/16 种偏移下的跨 64B 缓存行写悬崖并叠加界内逆向 `prefetcht0`，压缩侧通过两缓存行界内 `prefetcht0`、64 位统一字判断与仅限 32 位的 `never_inline` 将 L1/L2/RFO 缺失分别降低 15×/22×/29×。双布局（`primary`/`reversed`）四核（P 核 6/12，E 核 18/20）独立重算显示：**32 位百万行半密度随机在 P 核全面翻正并大幅领先最快实测 Highway `cf2ce3b1`**——压缩 alias **1.103–1.279×** / disjoint **1.141–1.146×**（原 0.865–0.931×），展开 alias **1.397–1.434×** / disjoint **1.231–1.237×**（原 0.866–0.911×），同时 E 核与真实 Chicago/cuDF 列进一步提速且 64 位零回归；保留 E 核 `expand m1048579-runs disjoint`（HW 0.963–0.967×）等负例，`.text`/`.rodata` 逐字节核验、严格 `x86-64-v3` ISA、大尺寸上下保护页与全量 `ReleaseSafe`/`ReleaseFast`/`baseline` 门禁全通过，见 [32 位位图对齐与预取证据](evidence/bitmap32_aligned_prefetch.md)。

在 `3c7a4c2` 之后，四 lane qword AVX2 精确存储（`src/ops/compact_qword_x86.zig::storeImpl`）以专用 512B `store_controls`（`count == 3` 高半区编码 `[b, c]`）、内存折叠 `vpermd` 与按计数精确分派取代 16 路间接跳转表（拒绝了退化 E 核与单块 `-51%` 的 `vpmaskmovq` 等 35 个中间方案），四入口代码缩至 132 条严格 `x86-64-v3` 指令（`.text`/`.rodata` 与测量对象逐字节一致）。真实 A/A 81,600 行/816 单元复算（`AA GM = 1.0010×`）显示：相对最快实测 Highway 几何平均从 `1.4317×` 升至 **1.4675×**，`>3%` 慢于 Highway 的单元由 64 降至 **39/816**（E 核 CPU 24 降至 **0/408**），CPU 4 `bits_store/128` 翻正至 **1.1490×**（混合 `p16` `0.643× -> 1.029×`）、`predicate_store/128` 混合 `p16` 由 `0.584×` 升至 **0.894×**（`+53%`）、`predicate_store/4096` 升至 **1.0647×**（`p16` 翻正至 **1.042×**）；均匀全满 `pat=15` 与 CPU 4 `predicate_store/128` `count==2/3`（最低 `0.721×`）保留负例，仍维持显式实验 opt-in 边界，见 [qword_mask_carrier.md](evidence/qword_mask_carrier.md)。

在 `20fa84c` 之后，普通 BF16 lexical 新增内聚模块 `bench/workloads/lexical_short.zig` 并将 `prepared32`/`wideUnprepared` 拆为 `noinline` 尾调用，对宽度 `2..31` 采用单遍融合校验与界内重叠 2/4 列 SIMD（基线 x86 通过 `fast_ctz` 门控避免 `tzcntq`/BMI 泄漏），同时收紧单列 2-token 融合循环与短单 token 重叠展开。264 进程/68,640 样本（CPU 6/12，ELF `96c03a6b...`，独立逐字节重算）显示：**全部 20 个有效合成形状及 2 条已知冻结序列在全部进程中 0 条落后于实测最快 Highway/Fearless**——先前短板全部翻正且大幅领先（`1×7` 相对 HW **1.523–1.581×** / FS **1.344–1.428×**，`7×3` HW **1.777–1.836×** / FS **2.188–2.276×**，`8×3` HW **1.297–1.368×** / FS **1.323–1.365×**，`9×3` HW **1.258–1.294×** / FS **1.185–1.212×**，`17×7` HW **1.194–1.204×** / FS **1.176–1.184×**），同时完整保持宽形状（`8192×512` HW 1.332–1.372× / FS 1.346–1.805×）与冻结 training/validation（HW 1.344–1.370× / FS 1.212–1.242×）；仅无效早退 `0×1` 存在序言微差（最低 HW 0.9810×），`test-workloads-audit` 严格基线/多档最终 ISA 与 `zig build test -Doptimize=ReleaseSafe` 全通过，见 [短宽度单遍重叠 SIMD 与完整负例](evidence/lexical_short_overlap.md)。

在 `47a113e` 之后，`Block.MaskAvx2`（`src/mask.zig::QwordAvx2`）进一步去除 `vmovmskpd` 后的冗余 `AND 15`，并将整数 `ne`（及有符号 `i64` `le`/`ge`）改为 `vmovmskpd` 后标量 `XOR 15` 反转，消除循环内向量全一反转链。真实 A/A 81,600 行/816 单元复测（`oldA/oldB` 几何平均 1.0088×）显示：相对 `47a113e` 几何平均 **1.0266×**，相对最快实测 Highway 升至 **1.4289×**（171 负单元）；其中 CPU 4 `predicate_register/4096` 从 0.9406× 提升至 **0.9952×**，`predicate_store/4096` 翻正至 **1.0152×**，CPU 24 `predicate_register/128` 提升 **1.1203×**（相对 Highway **1.5123×**，消除原 0.9046× 退化）；CPU 4 `predicate_store/128` 仍为 **0.8209×**（最差混合模式 0.5769×），仍保留显式实验边界，见 [qword_mask_carrier.md](evidence/qword_mask_carrier.md)。

在 `467efdd` 之后，四 lane qword 压缩新增构造感知的显式实验载体 `Block.MaskAvx2`（`src/mask.zig::QwordAvx2`）及 `compressMaskAvx2` / `compressStoreMaskAvx2`：保持默认 `Mask` 前 75 行与 `.lanes` 公开可变布局及旧 opt-in 机器码逐字节不变，通过标量 `u32` 低 4 位载体消除 `predicate -> movemask -> byte stack write -> canonical reconstruction` 成本。81,600 行/816 单元独立双重复算显示：相对原 opt-in 描述性几何平均 **1.1090698×**，相对最快实测 Highway **1.3868300×**；长 `bits_register/4096` 相对 Highway 升至 **1.609–1.688×**，消除原 0.53× 短板；但仍有 **205/816** 相对原 opt-in 负单元与 **173/816** 相对 Highway 负单元（含 CPU 4 长 `predicate_register/4096` 约 **0.9406×** 与 CPU 24 `predicate_register/128` 约 **0.9046×**），故严格保留显式实验 API，不修改默认 `Mask` 或宣称全面超越 Highway，见 [构造感知 qword Mask 载体与独立复核](evidence/qword_mask_carrier.md)。

在 `6560e39` 之后，普通 BF16 lexical 的多列内核拆分为内聚的 `bench/workloads/lexical_tiles.zig`：采用 8 组物理 4 列 f64 累加器、纯 128-bit 零交错 BF16 解包（消除移位与 256-bit 跨 lane 拆分）、f64 级 `vcmpunordpd` NaN 判定、≤64 token 行地址准备以及 >64 token 两 token 展开。228 份进程/59,280 条样本独立复算显示：真实冻结 training 相对基线 `6560e39` 达 **1.2433–1.2486×**（相对 `fixed8` **1.1764–1.1849×**，最快实测 Highway **1.3371–1.3440×**，最快实测 Fearless **1.2084–1.2120×**）；validation 达 **1.2466–1.2503×**（`fixed8` **1.1900–1.1966×**，Highway **1.3449–1.3494×**，Fearless **1.2316–1.2393×**），大表 `8192×512` 相对最快外库达 **1.3182–1.6367×**；`0×1/7×3/8×3/9×3` 仍保留负条件且不将已知冻结语料当作盲留出或默认 runtime 提升依据，见 [128-bit 零交错分块与完整负例](evidence/lexical_xmm_unpack.md)。

在 `8c3c191` 之后，普通 BF16 lexical 补充单列专用路径（`bench/workloads/lexical_scalar.zig`），消除 `width == 1` 的除法/行跨度检查并展开 2–3 token 累加；84 份进程/21,840 条样本显示 `1×1/1×2/1×3/1×32` 均显著超越基线及最快实测 Highway/Fearless，但 `1×7` 仍落后最快外库（0.8102–0.9626×），见 [单列专用路径与负例](evidence/lexical_single_column.md)。

在 `357c60c` 之后，普通 BF16 lexical 内核增加有序 32 列分块、精确单 token 展开和明确首 NaN 重放；九条真实外库路径另含向量化 Highway/Fearless 对照，最终 228 个进程/59,280 样本已独立复算。部分直接对象形状超越最快实测对照，但冻结序列仍有 Fearless 领先，见 [lexical 分块与所有限制](evidence/lexical_ordered_tiles.md)。四 lane qword 新增仅显式 opt-in 的精确 AVX2 压缩，81,600 行完整初筛相对旧 Zev 全部单元有收益，但 293/816 单元仍由 Highway 领先；两个后续寄存器方案被拒绝，见 [qword 新候选](evidence/qword_compact_optin.md)。本批核心/相关 workload/保护页共 92/92，最终 workload/ISA 36/36 构建步骤、ARM QEMU 数值/页边 4/4 通过；不把直接调用微基准当作 runtime 默认策略或跨平台全面领先。

本轮补充 Linux CPUID 线程许可守卫、整数树 4/8 项固定叶节点和位图错误回滚验证。主复核的 dispatch 三档各 32/32、核心/归约保护页 ReleaseSafe 82/82、内核/线程最终 ISA 59/59 构建步骤通过；ARM fixed-leaf QEMU 2/2 实际执行通过。局部性能收益、tiny 负证据与被拒绝重构分别见 [CPUID 许可](evidence/cpuid_permission.md)、[整数叶节点](evidence/integer_tree_leaves.md)、[位图复审](evidence/bitmap_validation_review.md)。未执行本轮拟发布提交的完整远端矩阵，不改变整体设计尚未完成的状态。

首批核心与 intrinsics 的实际验证见[本批证据](evidence/core_intrinsics.md)。剩余构建器、运行时计划和完整验收继续按下表推进。

内核构建、解析、外部包、缓存与负例证据见 [kernel_dispatch.md](evidence/kernel_dispatch.md)；构建身份与当前指令审计见 [identity_and_isa.md](evidence/identity_and_isa.md)。静态库多实例已验证，完整平台/优化矩阵与性能交付继续推进。

静态库多实例、多个优化等级、最终程序审计和 Linux CPU 解析修复见 [static_libraries_and_cpuinfo.md](evidence/static_libraries_and_cpuinfo.md)。

裁剪产物、ELF full/thin LTO、加载布局核对和 Mach-O 工具链限制见 [strip_lto.md](evidence/strip_lto.md)。

三类真实负载的计算契约、增量更新、BF16 逐位差分与线程共享见 [real_workloads.md](evidence/real_workloads.md)。

完整导入图的目标/优化复用修正见 [transitive_imports.md](evidence/transitive_imports.md)；计数内核的真实库对照、冷启动、体积与原始负证据见 [comparison_count.md](evidence/comparison_count.md)。

ad50073 的公开 CI 记录见 [ci_native_steps.json](evidence/ci_native_steps.json)：三种平台的内核/真实负载执行步骤通过，但 Linux 指令审计、macOS 解码器安装和 Windows 静态库步骤失败。当前补齐完整导入图修正、固定 Python 与公开错误/命中注释，仍需新流水线验证，不能将旧失败计为通过。

冻结文档的完整 Plan 训练/复验和拒绝决定见 [count_calibration.md](evidence/count_calibration.md)；Wasm 双模块三个优化等级的实际执行及 SIMD 整数修复见 [wasm_modules.md](evidence/wasm_modules.md)。当前门禁与历史原型已分开，见 [current_gates.md](evidence/current_gates.md)。

Clef-Flash 使用真实 BF16 输出权重行与 Hetu 的准备后选项跨度。两套冻结语料通过 Hetu 原始 lexical 逐位对照。完整 Zev Plan 的留出复验相对原基线提高 13.486 倍，仍略慢于固定 8 列 native 内联，未提升默认。45 份进程样本和相应指令审计关联到 `bench-gate`。[冻结 lexical 复验](evidence/hetu_lexical_calibration.md)

Windows tag 参数拆分与 Linux ELF 伴随身份误判的具体修正见 [ci_platform_fixes.md](evidence/ci_platform_fixes.md)。9f0fb77 的 Windows/macOS 全任务通过，Linux 已越过裁剪/LTO/Wasm 检查，停在 QEMU 安装，见 [ci_9f0fb77_status.json](evidence/ci_9f0fb77_status.json)。词向量的 14 路径真实 Highway/Fearless 对照、54 份独立进程归档、全部 BF16 位模式和独立消费程序 ISA 审计见 [comparison_lexical.md](evidence/comparison_lexical.md)；默认继续保留基线。

IEEE / Castagnoli 的 11 路径真实 Highway 对照、78 份归档、增量更新和初始单版本 auto 行为见 [comparison_crc.md](evidence/comparison_crc.md)。后续用真实 Vort 格式 API 冻结 gzip stored 和 VHDX 校验序列，完成完整 Plan 的训练、独立留出与关键长度复验。两种多项式相对基线均大幅改善，相对训练选出的最快合法对照均未通过默认准入；116 份原始样本已纳入 `bench-gate`。[冻结 Vort CRC 复验](evidence/vort_crc_calibration.md)

后续原语及独立候选见 [polynomial_intrinsics.md](evidence/polynomial_intrinsics.md)：补齐 AArch64 PMULL 和两种架构的 CRC 字/字节更新，两种多项式各自折叠；默认仍未提升。c81b0c8/c38c6b1 的三平台 CI 已成功，见 [ci_qemu_success.json](evidence/ci_qemu_success.json)，新原语的后续 native CI 仍需确认。

继续参考 Fearless SIMD 的精确查表、取偶数舍入与转换契约，本批新增八个可移植操作、六个直接 ISA 接口和四个普通切片消费内核，见 [intrinsics_extension.md](evidence/intrinsics_extension.md)。AArch64 Debug/ReleaseSafe、x86 两个优化等级编译和 Wasm scalar/SIMD 实际执行通过；x86 packed 直接接口明确使用原版 LLVM 后端，31b8c49 的 native 扩展步骤和 528 组 packed 实际执行已通过。

真实 Vort 四流 x2 Huffman 的单版本组、FSE 压缩语料、独立逐位/整帧参考、保护页及本机/x86 CI 性能记录见 [huffman_single_version.md](evidence/huffman_single_version.md)。单版本 Plan 为 0 字节；x86 的 30 份进程记录已复算并匹配 eba4bb2，但没有全面稳定收益。Windows 冻结字节检出修正后，30df6e4 的真实 FSE/Huffman 步骤和完整任务通过。

55b4c2d 的 Linux 全任务通过，同一个 baseline x86 程序原生和 qemu64 各验证 8,224 输入；原生命中三个额外档位，受限环境全部回退，见 [restricted_execution_ci.json](evidence/restricted_execution_ci.json)。后续修正 UTF-8 读取、CI 报告输出和冻结二进制 Git 检出属性后，30df6e4 的 Windows/macOS 全任务通过，包含附录与真实 Huffman，见 [ci_windows_checkout.md](evidence/ci_windows_checkout.md)；Linux 剩余 QEMU 目标执行失败。

该次 QEMU 步骤未使用公开错误报告器，注释只保留 `exit code 1`，具体架构/测试失败尚未确定。步骤现在通过报告器执行并串行构建，保持原来的 Debug 与双目标范围；等待新 CI 的可定位错误，不把旧失败归因于未经验证的原因。

独立对象已支持显式后端选择，注册指纹与构建身份包含请求配置；`backendFor` 与 `explain.backend` 从对象只读数据报告实际后端，并输出 Zig 版本。LLVM/自托管混合 ABI、身份变化/缓存复用、外部包拒绝和裁剪实际执行通过，见 [object_backends.md](evidence/object_backends.md)。CPU 能力与作用域准入没有改变。

进一步补齐独立 v2/v3/v4/VPOPCNTDQ 档位验证，修正 EVEX-512 执行模式与三项调优信息分类；27/27 编译/ISA 审计和 13 项分派测试通过，新 CI 分别验证原生和 qemu64，见 [profile_execution.md](evidence/profile_execution.md)。早先 RISC-V 浮点附近的定位已被完整整数失败注释纠正；Windows 测试产物命名和串行构建后，c6da1ea 的完整任务通过。

c6da1ea 的四个 x86 额外档位各自原生执行 4,112 组输入通过，qemu64 全部拒绝强选，见 [profile_execution/ci.json](evidence/profile_execution/ci.json)。RISC-V `averageCeil` 的 128/0 子字宽问题修正后，31b8c49 又暴露单 lane u32 `averageFloor` 的 2147483647/4294967295 问题；新的 64 位寄存器对齐已修正，4bec03b 的 Linux 完整 CI 及 RISC-V/AArch64 Debug QEMU 核心实际执行通过，见 [riscv_shift.md](evidence/riscv_shift.md)。AArch64 Linux HWCAP/原生 auxv 与 PMULL/CRC 独立步骤已在 QEMU 实际执行 4,112 组输入通过，18/18 交叉链接/ISA 审计继续保留，见 [arm_linux_execution.md](evidence/arm_linux_execution.md)。

完整标准标量 ABI 正例覆盖 12 种标量参数/结果和对应切片，增加参数寄存器溢出、整数/浮点混合类、交错切片、void 和逐位浮点传参检查。本机 Debug/ReleaseSafe 的 direct 与独立对象路径各 6/6 测试通过；32 位 Wasm 两个模块各 3/3 实际执行通过，x86/AArch64 Linux 各 20/20 编译/链接步骤通过；d701b61 的三平台 native ABI 步骤、Linux 完整任务和独立 Linux AArch64 QEMU ABI 均已通过，公开注释记录 x86_v3/arm_i8mm 命中，见 [scalar_abi.md](evidence/scalar_abi.md)。

x86 进程范围探测补齐 CPU 快照完整性：每个唯一 processor 必须有完整 flags，并与前后稳定的在线 CPU 集合逐一对应。缺失、重复、损坏或变化时不给 process 授权。本机 Debug/ReleaseSafe 各 18/18 dispatch 测试及 x86 ReleaseSafe 24/24 编译/最终 ISA 审计通过；ab31760 的 Linux 完整 CI、原生四档实际执行与 qemu64 回退均通过，见 [cpu_snapshot.md](evidence/cpu_snapshot.md)。

补齐发布归档消费路径：原版 Zig 从 URL/hash 解析到独立项目的 zig-pkg，native、baseline 与清空候选各实际验证 8,320 组输入，业务源码摘要不变；公开 GitHub 归档与本地 Git 归档各 24,960 组通过，Zig 包哈希相同。test-kernels-archive 的 2/2 步骤通过并纳入 CI/release-gate，f67b0a2 的三平台归档入口已实际通过，见 [archive_package.md](evidence/archive_package.md)。各目标的构建、执行、ISA 与性能状态分列于 [platforms.md](platforms.md)。

f67b0a2 的三平台完整 CI 与归档消费/撤销步骤已通过。继续补齐发布 Plan 热路径机器码审计：direct 静态路径、单指针和长度路由的实际函数槽来源及单次入口调用，11 项 CFG 正负例与 12 项 ISA/身份测试通过；本机两种优化等级实际执行、x86 LLVM/自托管和 Linux ARM 的 CFG/最终 ISA 验证通过，目标执行待新 CI，见 [hotpath.md](evidence/hotpath.md)。组身份改为独立数据对象，公开 build_id 引用实际导出字节，性能分界修改继续复用内核代码。

3da7d18 的 Linux/macOS 完整任务与热路径实际执行已通过；Windows 静态 namespace 负例暴露独立数据成员按需提取的所有权缺口，现增加每个嵌入根拥有的强实例函数，Windows 重复 namespace 被明确拒绝、不同 namespace 23/23 交叉链接通过，见 [static_ownership.md](evidence/static_ownership.md)。真实探测新增 seal 保护的失败阶段/原因与 probe_failure JSON，auxv 先完整验证再提交、缺少单项 tag 仍保留独立事实，23/23 dispatch 与本机 91/91、x86/ARM ISA 检查通过，见 [probe_failure.md](evidence/probe_failure.md)。3b5a250 的 Linux/Windows 完整任务及静态所有权、dispatch、Linux AArch64 HWCAP/热路径实际执行已通过；macOS 因托管 Runner 未取得而取消，保留完整 CI 未通过的状态。

Linux SVE 新增独立 `arm_sve` profile、HWCAP_SVE 与 PR_SVE_GET_VL 状态，以及按 WHILELO/CNTP 的实际有效 lane 推进的普通切片计数内核。ReleaseSafe/ReleaseFast 编译/最终 ISA 隔离与三个错误目标/后端负例通过，25/25 dispatch 测试及本机生成 Plan 通过。初次 CI 暴露链接 libc 的验证程序读取错误 startup auxv 来源，修正后 5cab793 两个专项任务的 128/256/512-bit、原 Plan 下的线程 VL 改变、保护页尾部及无 SVE 回退共 131,328 组输入全部通过，见 [sve.md](evidence/sve.md)。没有据本批开放默认性能提升，完整目标继续保留。

RVV 已新增按 VSETVLI 实际 lane 推进的字节原语、VLENB 读取和独立 ELF/HWPROBE/当前线程 OS 控制模型。ReleaseSafe/ReleaseFast 各 13/13 编译/对象审计步骤、28/28 dispatch、六项 RVV 编码/CSR 负例和既有 27 项 ISA/边界回归通过；共享 auxv 读取后的 RVV/SVE 与最终 SVE ISA 回归为 33/33 步骤通过。56322c4 的两个 RVV 基础任务和两个 SVE 回归任务均成功，八份 RVV 状态报告正确识别硬件 V，并在未知 prctl 时不授予许可。RVV 内核实际执行、正向 OS 许可、最终 ISA 隔离和线程绑定 Plan 尚未完成，不能计为完整 runtime 后端，见 [rvv.md](evidence/rvv.md)。93e2b13 仅增加 LICENSE，其三个 native 任务及两个 SVE 任务全部成功，确认上一版代码的完整 CI。

新增 `.scope = .thread` 的真实线程 Plan、独立密封 ThreadHost 与不复用 TLS 身份；调用和 explain 在进入内核前检查线程。30/30 dispatch、两个优化等级各 4,128 输入、错误线程零入口拒绝、Host 编译互换拒绝和三组最终 ISA 通过；process 热路径/ISA 35/35 步通过。20b0d98 的 Linux/Windows 两种优化及 macOS ReleaseSafe 共五套实际线程报告通过，macOS ReleaseFast 因未取得托管 Runner 取消，不计整个矩阵全部成功。自动亲和性/热插拔、固定 VL 保证和 RVV 状态集成仍待完成，见 [thread_plan.md](evidence/thread_plan.md)。下一步完整 RVV Linux guest 的预编译内核已固定摘要并准备，尚未启动或执行。

完整 RVV Linux guest 已新增基线 PID 1、独立对象入口计数、16,416 组差分、保护页尾部和真实 exec/off/on 许可转换验证程序；固定 initramfs 不需要宿主 root，独立归档工具核对 ELF 与设备节点、确定性通过。ReleaseSafe 10/10、ReleaseFast 8/8 编译/原语对象审计通过；修正 Ubuntu RISC-V QEMU 包名后，2d896d7 两个完整 guest 任务的真实许可、VLEN、内核执行、保护页和转换共 131,328 输入全部通过，见 [rvv_guest.md](evidence/rvv_guest.md)。它不替代最终 RISC-V ISA 隔离和 ThreadHost/runtime 接入。

RVV 已新增 Linux `.scope = .thread` 的 riscv_v Profile、真实 ThreadHost 的独立 ISA/current permission 与 control seal，并将完整 guest 改为生成式普通方法。RISC-V 最终 transfer/CSR/ISA 与对象身份检查接入，两优化等级各 20/20 步、31/31 dispatch、实际 baseline 低报拒绝通过；现有线程/process 行为及热路径为 68/68 步回归通过。0648229 的两个 full guest 任务已成功，八份新生成 Plan 的实际报告覆盖多 VLEN、无 V 与许可转换共 131,328 输入，未复用旧 raw ABI 成功作为证明，见 [rvv_runtime.md](evidence/rvv_runtime.md)。完整 native 矩阵尚未完成，默认 planned 保留基线。

Linux 线程冷绑定已修正原版 Zig 0.16 的缓存 TID 在 fork 后被继承的问题；16e2e36 的两个 Linux native 线程和两个 RVV guest 任务均成功，原始报告及公开报告的保留范围见 [thread_fork.md](evidence/thread_fork.md)。release-gate 已纳入线程行为/Host 负例/fork 与最终线程 ISA，完整公开报告修正待新 CI。其他 OS 的 direct 构建已解除线程测试误阻断，FreeBSD 内核 18/18 编译/链接通过，但两个默认消费程序的最终 baseline 因标准库 TZCNT/BMI 被拒绝，见 [direct_other_os.md](evidence/direct_other_os.md)。迁移 I/O、亲和性与解析后拓扑保证仍继续推进。

## 实现与证据

真实 probe I/O 的双线程 fiber 迁移实验已实现。`cd29896` 的原生 Linux x86/AArch64 和 RISC-V 完整 Linux guest 在两优化等级通过真实迁移；RISC-V 每档覆盖有 V/无 V，macOS driver 单独记录。独立 C ABI 切换边界、TLS 基址复用修正、源 Plan 有效、恢复线程仅基线、强选/错误线程零入口拒绝和最终 ISA 证据见 [thread_migration.md](evidence/thread_migration.md)。1c11ff8 的 Linux/RVV 完整公开 fork 报告已通过并独立归档。

Linux x86 探测改为完整在线集合验证成功才发布 CPUID/CPU flags 交集，迁移失败的 ThreadHost 只携带编译基线。生成 Plan 的绑核、恢复和读取中集合变化回归，以及本机和双架构交叉 ISA 检查见 [thread_affinity.md](evidence/thread_affinity.md)。

| 设计要求 | 当前状态 | 完成所需证据 |
|---|---|---|
| §1 普通切片函数、countStarts、satAdd | countStarts 外部包 direct/runtime 运行；satAdd 生成方法与原地调用通过 | 继续验证真实应用 |
| §1 addKernels、具名 Plan、一次 resolve | 已实现并通过独立消费包；实际入口计数通过 | 更多平台与完整验收 |
| §2 SIMD 与构建/探测分层 | build/dispatch/核心已分离，同源组共享基线与探测模块 | 完整最终符号审计 |
| §3.1 三种宽度、十种元素、rebind/repartition | 本机 Debug/ReleaseFast 核心与编译负例通过 | 继续随新后端验证 |
| §3.1 独立 mask、位序、布尔代数、select/count/first | 本机全宽度差分、跨描述符编译拒绝通过 | 继续随新后端验证 |
| §3.1 map/zip/countIf/findFirst/filterInto | 本机标量参考、偏移/尾长、原地/长度错误与重试通过 | 外部消费包与逐档验证 |
| §3.2 完整块/尾块、无自指针、一次尾部交付 | 本机复制遍历器、空输入与全尾长测试通过 | 继续随新后端验证 |
| §3.2 精确访存、元素对齐、无效 lane 不求地址 | 本机 Debug/ReleaseFast 哨兵和保护页通过 | 继续随新后端验证 |
| §3.2 稳定 compressStore、重复下标有序 scatter | 本机逐 lane 参考与保护页测试通过 | 专用替换须重新验证 |
| §3.3 数值规则、顺序独立于宽度、显式转换 | 本机抵消、符号零、NaN/无穷/次正规数、溢出与转换边界通过 | 继续随新后端检查 |
| §3.3 原语后端成本与真实调用方 | 已记录 builtin/组合/逐 lane 分类；文本、词向量与 CRC 样例验证部分原语的调用 | 其余原语消费方证据与专用替换收益 |
| 用户补充：参考 fearless_simd 扩充 intrinsics | 首批原语及 PMULL/CRC 后端后，继续新增精确查表、高位乘法、平均值、取偶数舍入、饱和转换，PSHUFB/TBL/packed 整数直接接口与四个消费内核；本机、跨目标编译、实际 Wasm、x86 native 528 组 packed、RISC-V Debug QEMU 及指令验证通过 | 完整默认性能准入仍待验证，见 intrinsics_extension.md |
| §4.1 direct/runtime/auto 与部署基线 | native/baseline 模式、原因与拒绝条件已实现；外部负例通过 | 扩展命名/抬高基线与平台矩阵 |
| §4.2 类型白名单、目标侧签名核对、切片 C ABI | 12 种标准标量与对应切片、寄存器溢出/混合类、交错切片、void/零参数/显式 noalias 通过，15 项负例保留；本机、32 位 Wasm、三平台 native CI 及 Linux AArch64 QEMU 实际 ABI 验证通过，x86_v3/arm_i8mm 命中已记录 | 完整聚合注释格式及其他平台完整任务待确认，见 scalar_abi.md |
| §4.3 按组复用对象、同名冲突与导入图身份 | 同名不同 namespace、相同注册复用、独立对象和模块身份通过，两个 runtime 静态库独立身份通过 | 扩展依赖配置矩阵 |
| §4.3 完整目标配置、强符号、跨 ISA 隔离 | 强符号、缺对象与静态 namespace 负例通过；独立数据对象后补齐根所有权函数，Windows 重复/不同 namespace 交叉链接与完整 native CI 通过；静态库/裁剪和 ELF LTO ISA 通过 | 新 macOS 完整 CI 因 Runner 未取得取消；Mach-O LTO 被 Zig 0.16 拒绝 |
| §4.3 缓存键、性能分界不重编内核、build_id | 源码/配置/实际对象 build_id 已实现；显式对象后端、身份变化/缓存复用及不同后端混合 ABI 通过，最终产物另记录摘要 | 扩展静态库与链接选项矩阵 |
| §5 特性闭包与完整执行需求 | 使用解析后特性集合，v2/v3/v4/VPOPCNTDQ 分类、EVEX-512 实际权限、独立子集/OS 状态和四个档位实际执行通过 | 其他目标及更多低报负例 |
| §5 x86 CPUID、XSAVE 守卫、XCR0 | 实际 x86 二进制守卫审计通过；完整 processor/flags 与稳定在线集合核对的 18 项 dispatch、最终 ISA 审计及 ab31760 原生四档/qemu64 实际执行通过 | 更多优化矩阵与计划创建后的拓扑变化验证 |
| §5 AArch64 Linux/macOS 与真实 OS 基线 | macOS sysctl 真实命中与回退通过；Linux HWCAP/HWCAP2 与原生 auxv、PMULL/CRC 的 4,112 组 QEMU 实际执行及对象/最终 ISA 审计通过 | Linux 硬件吞吐与更多部署环境验证 |
| §5 固定宽度 SVE/RVV、Wasm 模块分别交付 | Wasm 双模块与 Linux SVE 多 VL/无 SVE 实际执行通过；RVV thread-only riscv_v、真实 ThreadHost/生成 Plan 与最终 ISA 已接入，本地两优化等级检查及 0648229 full guest 131,328 输入通过，见 rvv_runtime.md | 硬件收益与更多发布配置未测；SVE2/其他宿主属于后续扩展 |
| §5 作用域、亲和性、线程向量状态、失败解释 | process/thread、快照 seal、SVE 当前 lane、线程零入口与 RVV control 已验证。`cd29896` 的双优化迁移通过。x86 Linux guest 两个优化等级验证 CPU 上下线、在线变化拒绝和不同 vCPU ISA 的交集 | 裸机拓扑变化和完整发布矩阵待验；调用方改变许可、依赖的 VL 或执行域后须重新解析。参见 x86_hotplug_guest.md |
| §6 逐入口策略、requires_len/prefer_from、deny/require | 纯选择器边界与生成专用入口 127/128、511/512 等测试通过 | 扩展策略与档位矩阵 |
| §6 纯选择器与真实可执行计划严格分离 | 选择器仅返回 ID；真实 Host 独立类型、seal 检查与受控绑定通过 | 完整 API 与调用路径审查 |
| §6 Plan 可复制、只读共享、固定大小、无热点分配/锁 | 可复制计划、固定数组、四线程共享及 ARM/x86 LLVM/自托管最终 CFG/ISA 通过；Linux/Mac 原生及 ARM QEMU 热路径实际 CI 通过，见 hotpath.md | 新诊断冷数据布局 CI 与更多配置 |
| §6 explain、拒绝原因、writer、实际命中证据 | writer、选择 ID、实际计数、对象后端/Zig 版本，以及密封的失败阶段/原因和完整/部分 auxv 诊断通过，见 probe_failure.md | 新探测失败来源的目标执行及最终产物矩阵 |
| §7.1 构建负例、选择器性质、逐档差分 | 构建负例、纯选择器分界与性质、本机真实可用档位差分已通过 | 扩展各平台逐档参考比较 |
| §7.1 对象与最终产物指令隔离 | AArch64 direct/runtime、x86 baseline/v3、静态库、多组裁剪与 ELF full/thin LTO 审计通过；10 项 ISA 自检、17 项伴随文件自检及实际对象低报拒绝通过 | 扩展档位与剩余平台矩阵 |
| §7.1 基线受限环境和额外档位实际执行 | baseline Linux 的 8,224 输入差分、实际入口计数和 ISA 审计通过；55b4c2d 原生与 qemu64 两种实际执行均通过，额外命中/全基线回退已验证 | 继续随其他档位验证；模拟器不计为硬件吞吐 |
| §7.2 静态/对象/Plan/冷启动/Highway/Fearless 对照 | 计数/词向量已接入 Highway/Fearless；CRC 两种多项式接入真实 Highway，13 长度×三进程、增量校验、体积与独立 ISA 审计通过 | CRC Fearless 适配器、Huffman 对照及真实调用分布复验 |
| §7.2 负载校准、冻结复验、95% 区间和退化门槛 | 文档行计数的真实完整 Plan 已完成独立冻结复验并拒绝默认提升，原始区间及退化验证通过 | 其他负载和部署场景复验 |
| §7.3 ICUZ/Vort/Hetu 与 Huffman 负对照 | 三类样例与真实 Huffman 单版本组通过本机语义/路径、独立参考、保护页与 ISA；Windows 真实 FSE 步骤通过；本机 18 份和 x86 CI 30 份性能归档复算通过 | 完整工程集成与冻结分布复验 |
| §8 外部包使用、CI、平台状态、可撤销优化 | URL/hash 发布归档的独立消费、三种部署/撤销配置各 8,320 组、公开与本地归档同哈希、README、平台四类状态及 f67b0a2 三平台完整 CI/归档消费已实现 | 剩余平台、线程/VL 与性能证据 |
| 附录 原版 Zig 多对象验证程序 | 三个源文件与设计逐字一致；原版 0.16 本机 8320 输入匹配两个对象，x86 baseline/v3 交叉链接通过 | 见 appendix_proof.md；该私有程序不提供运行时准入或吞吐证据 |

## 参考与取舍

`jxl_simd` 仅作为真实图像负载的参考，优先吸收布局/访存融合、小块转置网络、逻辑宽度与 ISA 分离、准备式查表和显式格式转换；保持 Zev 的通用定位与数值契约，不以其接口清单作为实现目标。源码判断与具体落点见 [jxl_simd_reference.md](jxl_simd_reference.md)。

结合 Highway/Fearless 的交错访存和宽度选择，已实现 2/3/4/8 通道的精确布局接口、静态 zip/unzip/shuffle 网络及 NEON 128/64-bit LD/ST 结构指令。RGB/立体声消费交错接口，纯 RGBA 交换通过实测选择预加载四向量的静态排列；逐进程区间、被淘汰候选、保护页和最终指令证据见 [interleaved.md](evidence/interleaved.md)。本批针对性验证不替代完整发布矩阵或冻结负载校准。

实现已核对 [Fearless SIMD](https://github.com/linebender/fearless_simd/tree/a0fac979d4c859921e0b337496445494cc1167a6) 的核心接口、档位选择、能力 token、可选 `#[simd]` 和数值契约。它已有专用 intrinsics 后端与系统测试；其固定宽度归约确定性不意味着 native 宽度变化时结果相同。Zev 继续采用普通 Zig 内核、独立目标对象及逐入口长度策略，借鉴其明确数值契约与逐后端验证方式。已有计数和词向量的同契约对照：当前普通 lexical native/Plan 在中等规模落后于 Fearless，fixed8 在部分形状有收益；不宣称 Zev 整体快于它，不据合成输入提升默认策略。

原型代码移到 `bench/prototype.zig`，历史实验与负证据保留。新包不导出原型 API；原型基准只通过显式目标构建，避免进入日常核心验证。
