# 原语与直接 ISA 接口

`Block(T, width).V` 是 Zig 原生向量，普通运算继续使用 Zig 的 `+%`、`+|`、`&` 等运算符。本页记录额外原语的语义与实现方式。可移植原语保证同一契约；具体是否使用单条硬件指令，取决于编译目标及最终反汇编。

## 可移植原语

| 接口 | 契约 | 当前实现 |
|---|---|---|
| popCount、clz、ctz | 每 lane 位计数；零输入 clz/ctz 返回元素位宽 | Zig builtin |
| byteSwap、bitReverse | 每 lane 重排字节或位，保留全部位 | Zig builtin |
| shiftLeft、shiftRight | 移位量类型限定在元素位宽内；有符号右移为算术右移 | Zig 向量移位 |
| rotateLeft、rotateRight | 按元素位宽旋转，无符号位语义，零旋转保持原值 | 向量移位与 OR |
| saturatingAdd、saturatingSub、saturatingAbs | 饱和整数运算；最小负数的绝对值为最大正数 | Zig 饱和运算与 select |
| widen、wideningMul、pairwiseWideningAdd | 保持整数符号性；乘法至少双宽；相邻两元素加到更宽结果 | 显式提升与运算 |
| mulHigh | 完整整数乘积的高半部；有符号乘积按算术右移语义向负无穷取整 | 双宽整数向量组合；64-bit lane 使用内部 128-bit 乘法，可能逐 lane 展开 |
| mulQ15RoundSat | `i16` 逐 lane 计算 `(a*b + 16384) >> 15` 并饱和到 `i16`，正负半值都向正无穷取整 | x86-64 LLVM AVX2 16 lane 使用 VPMULHRSW，并修正 `-32768 * -32768`。AArch64 LLVM NEON 4 或 8 lane 使用 SQRDMULH。其他路径使用 `i32` 乘积 |
| mulAddPairs | `i16` 逐 lane 相乘，将相邻两个乘积按模 `2^32` 相加，返回半数 `i32` lane。至少需要两个输入 lane | x86-64 LLVM AVX2 16 lane 使用 VPMADDWD。通用路径使用 `i32` 乘积和重排 |
| averageFloor、averageCeil | 无溢出的 `(a+b)/2`，分别向负无穷/正无穷取整；支持全部整数元素 | 位运算、移位与加法 |
| narrowSat、narrowWrap、bitReinterpret | 分别饱和、保留低位、保留完整位模式 | 可移植组合与 builtin |
| fusedMulAdd | 明确单次舍入，区别于普通乘加 | @mulAdd |
| sqrt、floor、ceil、trunc、round | Zig 数值语义；round 的中点远离零 | Zig builtin |
| roundTiesEven | 中点取偶数，保留符号零、NaN 位模式与无穷；已无小数位的大数保持原值 | 严格浮点比较、floor、位操作与 select，不修改线程舍入模式 |
| intToFloat(U, value) | 固定 lane 数的数值转换，使用 Zig `@floatFromInt` 舍入语义 | Zig builtin |
| floatToIntSat(U, value) | 向零截断后饱和；NaN 为零，无穷饱和；所有失效输入在实际转换前替换为零 | 精确的二次幂上界、比较、select 与 builtin |
| minNumber、maxNumber | 忽略单个 NaN，两个 NaN 返回规范 quiet NaN；零并列时 min 取负零、max 取正零 | 比较、位操作与 select |
| shuffle | 编译期 lane 索引，越界为编译错误 | @shuffle |
| interleaveLow/High、deinterleaveEven/Odd | 按逻辑 lane 交织与反交织，支持单 lane | @shuffle |
| loadInterleaved、storeInterleaved | 连续帧与 2/3/4/8 个通道向量互换；元素对齐、逐位保留；Full/Tail 的 offset 和 len 按帧计，尾部 fill 按通道提供 | 2/4/8 通道用 zip/unzip 网络，3 通道用静态 shuffle；128/64-bit NEON 向量用 LD2/3/4、ST2/3/4；尾部递归使用精确较窄块 |
| storeInterleavedNarrowSat | 源 `Block` 的 2/3/4/8 个整数通道逐 lane 饱和到窄整数，再精确写入连续帧 | 复用 `narrowSat` 与交错写入。LLVM AVX2 将四个 8-lane `i32` 通道饱和并写成 32 字节 RGBA。[imx 消费证据](evidence/imx_avif_i420_store.md) |
| storeU24Le | `Block(u32, width)` 将每个词的低 24 位按小端顺序写出，恰好写入 `3 * N` 字节 | 通用路径复用三通道字节交错写入。x86-64 LLVM SSSE3 的 4-lane 路径精确写入 8+4 字节，AVX2 的 8-lane 路径写入 16+8 字节。[4-lane 对照](evidence/imx_png_xmm4.md) |
| tableLookup、tableLookup2 | `u8` 向量的运行时全宽查表；分别从一个表或 a 后接 b 的表取值，越界一律为零；索引类型与值向量相同 | NEON 用 TBL。x86 LLVM 用 SSSE3 PSHUFB、AVX2 跨块查找或 AVX-512 VBMI 全宽排列。未覆盖的目标、宽度和编译期求值用逐 lane 实现 |
| compress、expand | 稳定压缩到低 lane，再按 mask 展开；保留 NaN payload 与符号零 | 逐 lane 可移植实现 |
| compressStore、gather、scatter | 精确写入、失活 lane 不访问地址、重复下标按 lane 升序提交 | `compressStore` 在 x86-64 LLVM AVX2+POPCNT 使用 8/16/32 lane 字节排列。其它配置及通用 gather/scatter 使用逐 lane 实现。[AVX2 对照](evidence/byte_filter_x86.md) |
| compressStoreNeon | 16 个 `u8` 或 `i8` lane 的稳定压缩，目标至少有 `mask.count()` 个元素，无需 padding | 小端 AArch64 LLVM + NEON；全选整块写，全空不访问目标，混合 mask 用 TBL 和精确子块写入。[实测与指令](evidence/byte_filter.md) |
| gatherAvx2 | 4/8 个 `u32`、`i32` 或 `f32` lane；活跃 `u32` 元素下标须小于切片长度并落入非负 `i32` 范围。失活 lane 逐位保留 `fill` | x86-64 LLVM AVX2 的带掩码 `VPGATHERDD`。安全检查模式验证活跃下标。[短 RGB 展开与保护页](evidence/avx2_rgb_gather.md) |

x86-64 LLVM AVX2 的三通道 `storeInterleaved` 在 32 个 8 位 lane 或 16 个 16 位 lane 时，先分别在两个 128 位半块内重排，再用三个 32 字节存储写出连续帧。

mask 的 `andWith/orWith/xorWith/invert` 表达布尔代数。`select` 对值进行选择，不短路计算，不代替掩码访存。

## 直接 ISA 接口

```zig
const z = @import("zev");

// 在独立编译的 x86_64+pclmul 内核对象里：
const product = z.intrinsics.x86.carrylessMul(a, b, 0, 1);

// 在独立编译的 aarch64+dotprod 内核对象里：
const unsigned_dot = z.intrinsics.aarch64.dotU8(acc, bytes_a, bytes_b);
const signed_dot = z.intrinsics.aarch64.dotI8(signed_acc, signed_a, signed_b);
const byte_sum = z.intrinsics.aarch64.sumU8(bytes); // @Vector(16,u8) -> u16

// 在独立编译的 x86_64+ssse3 对象里：
const raw = z.intrinsics.x86.shuffleBytes(bytes, indices);
// 在基线 aarch64+neon 对象里：
const zeroing = z.intrinsics.aarch64.tableLookup(bytes, indices);
```

`carrylessMul` 接收两个 `@Vector(2,u64)`，用两个编译期 lane 选择参数返回完整 128-bit 多项式乘积，直接发出 PCLMULQDQ。`dotU8/dotI8` 每四个字节的乘积累加到一个 32-bit lane，按整数回绕语义分别发出 UDOT/SDOT。

`sumU8` 接收十六个无符号字节，返回完整的 `u16` 和（0..4080）。它使用基线 NEON 的 UADDLV，并由编译器将结果传出到标量寄存器；不回绕、不饱和，不改变浮点控制状态。缺少 AArch64/NEON 的编译目标会被拒绝。文本计数样例用它累加 0/1 判定值，通用 `Mask.count` 继续保持可被编译器折叠的实现。

| 直接接口 | 指令与特性 | 精确契约 |
|---|---|---|
| x86.shuffleBytes | PSHUFB，SSSE3，16 个字节 | bit 7 为 1 时输出零；否则按低四位选择。16..127 会映射回 0..15 |
| aarch64.tableLookup | TBL，NEON，16 个字节 | 索引 0..15 取值，其余全部为零 |
| x86.mulHighU16 / mulHighI16 | PMULHUW / PMULHW，SSE2，8 个 lane | 无符号/有符号 16×16 完整乘积的高 16 位 |
| x86.averageU8 / averageU16 | PAVGB / PAVGW，SSE2，16/8 个 lane | 无溢出的向上取整平均值 |
| aarch64.loadInterleaved128 / storeInterleaved128 | LD2/3/4、ST2/3/4，NEON，每通道 128 bit | 支持十种标准元素与 2/3/4 通道，只要求元素对齐，精确访问 channels×16 字节 |
| aarch64.loadInterleaved64 / storeInterleaved64 | LD2/3/4、ST2/3/4，NEON，每通道 64 bit | 支持不超过 32 bit 的标准元素与 2/3/4 通道，精确访问 channels×8 字节 |

PSHUFB 与 TBL 的原始契约不同，直接接口保留硬件语义。`Block(u8, ...).tableLookup` 按整个逻辑向量索引，所有越界索引清零。AArch64 LLVM 每 16 个结果 lane 使用一条 TBL2 或 TBL4，两份 64 字节表分别查找后合并。x86 LLVM 在 AVX2 目标上每次处理 32 个结果 lane，用饱和加法将越界检查合入 `VPSHUFB` 的零化位，再按原索引高位选择表块。AVX-512 VBMI 对 64 个结果 lane 使用全宽排列，较窄的 VBMI 路径另需 AVX-512 VL。x86 baseline 和 AVX2 已完成实际执行，VBMI 有最终 ISA 审计。两套目标均用 imx 的真实 PNG 索引面比较 RGB 展开，AVX2 实测同时包含 Highway 全宽和 gather 路径。[NEON 证据](evidence/palette_lookup.md) · [x86 证据](evidence/palette_lookup_x86.md)

本批 x86 packed 直接接口需要原版 Zig 的 LLVM 后端：PAVGB/PAVGW 在 0.16 的自托管 x86 Debug 编码器中被拒绝。直接调用在该后端上给出明确的 `-fllvm` 编译错误；独立 `b.addObject` 可设置 `use_llvm = true`。`test-intrinsics` 的 x86 产物明确选择原版 LLVM，包含 Debug 优化等级。可移植 `Block` 操作继续支持默认 Debug 后端，字节查表在该后端采用逐 lane 实现。编译器没有修改，直接接口没有换成标量算法。

通过 `addKernels` 注册专用入口时可用 `.object_backend = .llvm`。该选择只作用于独立专用对象，基线仍使用消费程序的后端；`explain` 报告实际对象后端。不同后端的对象通过同一普通切片 ABI 链接，验证见 [object_backends.md](evidence/object_backends.md)。

## SVE 普通切片内核

`intrinsics.sve.countStarts(bytes: []const u8) usize` 统计 UTF-8 非 continuation 字节，即 `(byte & 0xc0) != 0x80`。它不验证 UTF-8 的整体合法性。函数使用 WHILELO、谓词 LD1B、CMPNE 与 CNTP，每轮按实际有效 lane 数推进；尾部只加载输入范围内的字节，空切片不访问地址。

此接口要求 AArch64+sve 和原版 Zig LLVM 后端。通用 Linux 发行程序可将调用包装为普通切片函数，并在 `addKernels` 中注册 `.cases = .{.{ .profile = .arm_sve, .entry = "countStartsSve" }}`，使用 `.object_backend = .llvm`。`arm_sve` 只在 Linux AArch64 runtime 模式编入；真实 Host 需要同时确认 HWCAP_SVE、解析后目标的独立 FP16 需求与 SVE OS 状态。没有 `prefer_from` 时默认计划仍调用基线；`pick = .available` 或明确 `require` 才使用可用候选。

`explain.sve_vector_bytes` 是探测线程在创建 Host 时的 VL 快照，不是执行时查询。内核不以它计算步长，也不调用 PR_SVE_SET_VL；同一 Plan 在外部改变 VL 后仍按当前有效 lane 工作。它使用普通 C ABI 与非 streaming SVE 上下文，不支持 SME streaming 调用约定。`Block(T, width).V` 继续保持编译期固定 lane，SVE 的无固定尺寸值留在专用内核内部。验证与限制见 [sve.md](evidence/sve.md)。

## RVV 原语与当前验证范围

`intrinsics.rvv.countStarts(bytes)` 用 VSETVLI 的实际返回值推进切片，VLE8.V 只加载当前有效元素，VAND.VX、VMSNE.VX 和 VCPOP.M 统计非 UTF-8 continuation 字节。`intrinsics.rvv.vectorBytes()` 读取 VLENB，返回硬件 VLEN 的字节数。两个接口都要求 RISC-V 64+v、原版 LLVM 后端与调用线程的真实执行许可；使用普通标量 ABI，VL/VTYPE 与向量寄存器保留在内核内部。

当前已验证两个优化等级的独立对象、全部对象指令、实际低报拒绝及编译特性/后端拒绝。`riscv_v` 仅在 Linux `.scope = .thread` 编入，真实 ThreadHost、生成 Plan 与最终 ISA 已接入；0648229 的新生成 Plan 在完整 guest 的两优化等级、多 VLEN/无 V 和真实许可转换中共 131,328 输入执行通过，见 [rvv_runtime.md](evidence/rvv_runtime.md)。OS 控制分别记录 current、next-exec 和 inherit，未知或关闭的当前许可不被其他字段授权。process scope 不编入 RVV。

## 数值转换与消费验证

`floatToIntSat` 使用排他的二次幂上界，不将 `maxInt` 转成浮点后直接比较；后者会在 f32/i32 或 f64/i64 上将最大整数舍入为超出目标范围的值。需要先取偶数舍入时，显式组合 `D.floatToIntSat(u8, D.roundTiesEven(x))`。

[消费示例](../examples/intrinsics.zig) 包含普通切片形式的十六进制编码、Q0.16 增益混合、PCM 转换与灰度量化。它们覆盖本批所有可移植接口类别，并分别说明长度、数值及尾部契约。相邻项目的 ICUZ UTF 转换控制表和 Xun PCM 模块是需求参考；本批没有修改这些项目的依赖或生产路径。

[布局消费示例](../examples/interleaved.zig) 使用交错访存交换 RGB 通道及合并平面立体声。纯 RGBA 通道交换使用四个预加载的字节向量与静态 shuffle，尾部处理完整 16 字节和精确单像素；不需要逐通道算术时，避免平面拆分能降低成本。真实 Highway/Fearless 的同条件比较、负候选和最终指令证据见 [interleaved.md](evidence/interleaved.md)。

函数检查**当前编译对象**的架构和必需特性。缺失特性是编译错误，不退到另一种算法。编译目标准入不证明运行机器具有该能力；通用发行程序须通过真实硬件探测和生成计划选择对象。运行时计划已实现，可以将直接接口放在专用入口中，用 `cases` 注册对应档位；基线入口必须提供满足同一契约的实现。

这些接口采用 Zig 编译器自身的 inline assembly，不需要外部 C/C++ 依赖。原语与直接指令的测试分开：`test-core` 验证可移植语义，`test-ops-extension` 可单独执行本批操作；`test-intrinsics-examples` 检查真实切片消费内核；`test-intrinsics` 仅执行当前编译目标支持的直接指令，`test-intrinsics-negative` 和 `test-ops-extension-negative` 分别验证 ISA 特性和元素类别拒绝。未执行的 ISA 单独记录，不计为硬件验证通过。

首批验证见 [core_intrinsics.md](evidence/core_intrinsics.md)。查表、整数和数值转换的默认/LLVM 后端、实际 Wasm 执行与指令记录见 [intrinsics_extension.md](evidence/intrinsics_extension.md)；31b8c49 的 x86 native 扩展步骤及 528 组 packed 实际差分已通过，不作为吞吐证据。
