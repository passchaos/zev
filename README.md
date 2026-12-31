# zev

可移植 SIMD 与函数多版本编译库，使用 Zig 0.16。完整接口与验收要求见[目标设计](docs/design.md)，当前交付证据见[实现清单](docs/implementation.md)。

实现正在按目标设计推进。当前提供 SIMD 核心、`addKernels`、独立目标对象、硬件探测、按入口和长度选择的具名 `Plan`。完整指令审计、更多平台的运行证据和性能校准仍在推进，状态见实现清单。

生成模块提供基于源码、配置和实际对象的 `build_id`。`zev.auditKernels(b, exe, text)` 可将对象与最终产物的 ISA 检查加入构建；审计方法与当前范围见 [构建身份与指令审计](docs/evidence/identity_and_isa.md)。

多个内核组或静态库可以使用 `zev.auditKernelGroups(b, exe, modules)` 统一审计。两个独立 runtime 静态库的真实运行、重复 namespace 拒绝与 Linux 解析修复见[本批证据](docs/evidence/static_libraries_and_cpuinfo.md)。

额外原语与直接 ISA 接口见 [intrinsics 说明](docs/intrinsics.md)。可移植层包含位计数、移位/旋转、宽化、饱和、运行时字节查表、高位乘法、平均值、ties-to-even 舍入与饱和数值转换；直接层包含 x86 PCLMULQDQ/PSHUFB/SSE2 整数操作，以及 AArch64 PMULL、CRC、UDOT/SDOT、TBL。普通切片消费示例见 [examples/intrinsics.zig](examples/intrinsics.zig)。

`Block` 还提供 2/3/4/8 通道的精确交错访存，完整块与尾部都无需 padding；NEON 目标使用 128/64-bit LD2/3/4、ST2/3/4。RGB、RGBA 与平面立体声示例见 [examples/interleaved.zig](examples/interleaved.zig)，真实 Highway/Fearless 性能比较与实现取舍见 [布局证据](docs/evidence/interleaved.md)。

Linux AArch64 还提供 `intrinsics.sve.countStarts` 与独立的 `arm_sve` 候选，按执行线程实际有效的 lane 处理切片。HWCAP、OS 状态与探测时的线程 VL 分别记录，默认策略仍保留基线；构建、执行与性能证据见 [SVE 说明](docs/evidence/sve.md)。

RISC-V 的 `intrinsics.rvv.countStarts/vectorBytes` 已有实际 lane 原语和完整 Linux guest 执行证据。Linux 的 `riscv_v` 仅在 `.scope = .thread` 编入，ELF 初始状态、HWPROBE 硬件能力与当前线程许可分别建模；真实 ThreadHost/runtime 与最终 ISA 已接入，新生成 Plan 在两个优化等级、多 VLEN/无 V 和真实许可转换下的 131,328 输入执行通过，见 [RVV runtime](docs/evidence/rvv_runtime.md)。

`addKernels` 可用 `.scope = .thread` 生成绑定到初始化线程的 Plan，错误线程会在进入内核前被拒绝；`checkThread()` 提供显式错误检查。默认 process Plan 可只读共享。身份、重新探测前提与证据见 [线程 Plan](docs/evidence/thread_plan.md)。

Linux x86 探测还检查执行线程的 CPUID 许可；禁用或无法确认时不执行 CPUID/XGETBV，保守回退到编译基线。真实禁用回归、Plan 执行与最终 ISA 复核见 [CPUID 许可守卫](docs/evidence/cpuid_permission.md)。位图错误回滚的多优化等级验证及被拒绝重构见 [位图校验复审](docs/evidence/bitmap_validation_review.md)。

普通 BF16 lexical 示例已采用有序列分块、短宽度单遍重叠 SIMD（`lexical_short.zig`）与精确单 token 展开，保持有限值的 f64 累加、首 NaN 优先级与 BF16 舍入。在 i9-13900K 上，覆盖 1×1 至 8192×512 的全部 20 个有效合成形状及两条已知冻结序列均已超过独立 fixed8 与当前实测最快 Highway/Fearless 对照（仅无效早退 `0×1` 与非目标微架构不作领先宣称，已知冻结序列不作为盲留出或 runtime 默认准入证明）。完整 264 进程记录、全部负条件及独立 workload 最终 ISA 见 [短宽度单遍重叠 SIMD 证据](docs/evidence/lexical_short_overlap.md) 与 [128-bit 零交错分块证据](docs/evidence/lexical_xmm_unpack.md)。

## 获取依赖

在新的消费项目中初始化构建根，再获取已验证的 Git 快照。Zig 会将 URL 与实际包哈希写入 `build.zig.zon`；版本更新时替换所选提交即可。

```sh
zig init
zev_commit=$(git ls-remote https://github.com/passchaos/zev.git refs/heads/main | cut -f1)
zig fetch --save=zev "https://github.com/passchaos/zev/archive/$zev_commit.tar.gz"
```

普通模块通过 `dep.module("zev")` 导入，构建 API 通过 `@import("zev")` 使用，见下方示例。原版 Zig 0.16 的包缓存位于消费项目的 `zig-pkg`；库可直接从该缓存构建。公开归档与本地 Git 归档的同哈希、独立消费及撤销候选验证见 [archive_package.md](docs/evidence/archive_package.md)，各平台的构建、执行、ISA 与性能范围见 [platforms.md](docs/platforms.md)。

## 写一个普通 Zig 内核

```zig
const z = @import("zev");

pub fn countStarts(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}

fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
```

`D.V` 是 Zig 原生向量，向量宽度在编译期决定。`countIf` 对有效输入字节调用逐 lane 谓词。LLVM AVX2 + POPCNT 的字节路径按输入长度选择精确的首尾读取和分批计数。该示例统计非 UTF-8 续字节，输入有效时结果等于码点数。

## 显式处理块与尾部

```zig
pub fn satAdd(a: []const u8, b: []const u8, out: []u8) usize {
    const D = z.Block(u8, .native);
    const n = @min(a.len, b.len, out.len);
    var it = D.chunks(n);
    while (it.full()) |c| c.store(out, c.load(a) +| c.load(b));
    if (it.tail()) |t| t.store(out, t.loadOr(a, 0) +| t.loadOr(b, 0));
    return n;
}
```

所有显式宽度以元素数计：`.native`、`.{ .cap = 8 }`、`.{ .fixed = 4 }`。完整块只要求元素对齐；尾块精确读写有效长度，不要求额外 padding。输出与输入的处理范围必须完全相同或不相交。

`Block.expandLoad(src, mask, fill)` 要求 `src.len >= mask.count()`，仅此前缀需要可读。它按 lane 下标递增将前缀元素填入掩码选中的位置，其余位置填入 `fill`，并保留源元素和填充值的位模式。空掩码不访问源内存。x86-64 LLVM 目标启用 AVX2 和 POPCNT 时，8、16、32 个 `u8` 或 `i8` lane 的 `expand` 和 `expandLoad` 使用字节重排。8 个 32 位 lane 和 4 个 64 位 lane 使用全宽重排。通用实现覆盖其余配置和编译期调用。 [读取契约与保护页](docs/evidence/expand_load.md) · [字节对照](docs/evidence/expand_load_avx2.md) · [32 位列恢复](docs/evidence/expand_load_dword_avx2.md) · [32 位寄存器展开](docs/evidence/expand_register_dword_avx2.md) · [64 位展开](docs/evidence/expand_qword_avx2.md)

`Block.compress(mask, value)` 把选中的 lane 按原顺序移到低位，其余 lane 填正零。`Block.compressStore(dst, mask, value)` 仅写入选中元素，返回写入数。启用 AVX2 和 POPCNT 的 x86-64 LLVM 目标为 8 个 `u32/i32/f32` lane 使用全宽重排和精确掩码写入。 [32 位压缩对照与保护页](docs/evidence/compress_dword_avx2.md)

四个 `u64/i64/f64` lane 还可显式使用 `compressAvx2` / `compressStoreAvx2` 的实验后端：精确普通写入，不需要 padding，空/单命中/全命中 store 绕过重排。它在完整筛选中快于旧 Zev，但仍有 Highway 更快的条件，因此不替换默认后端。要求 LLVM AVX2 + POPCNT；参见 [qword 新候选及全部负证据](docs/evidence/qword_compact_optin.md)。

`Block.insertAndShiftRight(value, position, inserted)` 在给定 lane 插入一个元素，将后缀向高下标移动一格，并丢弃原末项。例如在 `{ 10, 20, 30, 40 }` 的位置 1 插入 99，得到 `{ 10, 99, 20, 30 }`。位置可以在运行时给出，取值满足 `0 <= position < Block.N`。[位模式与完整编码对照](docs/evidence/position_insert.md)

`Block.storeWithInsert(dst, value, position, inserted)` 将整块和新增元素写入 `dst` 的前 `Block.N + 1` 项，保留原末项。位置 0 表示前插，位置 `Block.N` 表示追加。例如对 `{ 10, 20, 30, 40 }` 在位置 1 插入 99，输出为 `{ 10, 99, 20, 30, 40 }`。[精确写入与完整编码](docs/evidence/insertion_store.md)

`map`、`zip` 在写入前检查长度；`filterInto` 返回 `{ consumed, written }`，输出容量不足时停在第一个无法写出的命中元素之前。回调必须逐元素独立，不能依赖调用次数或向量宽度。

`expandBitmapInto(T, src, bitmap, bit_offset, dst, fill)` 按低位优先的位图恢复整段数据。源元素数等于位图窗口中的置位数。源可以是目标的精确前缀，也可以与目标不相交。范围、置位数与重叠错误在写入前返回。32 位和 64 位元素的 AVX2 + POPCNT 路径从已检查的密集输入取后缀窗口。 [整段展开](docs/evidence/expand_bitmap_into.md) · [64 位原生 Parquet 对照](docs/evidence/expand_bitmap_qword.md)

```zig
var values = [_]i32{ 7, 11, 0, 0 };
try zev.expandBitmapInto(i32, values[0..2], &.{0b0101}, 0, &values, 99);
// values is { 7, 99, 11, 99 }.
```

`compressBitmapInto(T, src, bitmap, bit_offset, dst)` 按低位优先的位图稳定压缩 `src.len` 个元素并返回写入数。实际写入前缀可以从源首项开始，也可以与源不相交。调用方须初始化所有源元素。位图范围、容量和重叠均在写入前检查。 [整段压缩与 Parquet 写入](docs/evidence/compress_bitmap_into.md)

```zig
var rows = [_]i32{ 7, 99, 11, 99 };
const written = try zev.compressBitmapInto(i32, &rows, &.{0b0101}, 0, &rows);
// written is 2, and rows is { 7, 11, 11, 99 }.
```

浮点 `sumOrdered(T, src)` 按下标从正零累加，`sumTree(T, src)` 每轮相邻配对，奇数尾项原样进入下一轮。整数使用 `sumOrderedAs(T, Acc, src, overflow)` 或 `sumTreeAs`，明确累加类型与 `.checked`、`.wrapping`、`.saturating` 规则。[确定性树归约优化与对照](docs/evidence/tree_sums.md) · [严格浮点固定叶节点与保护页验证](docs/evidence/tree_sum_leaves.md) · [无符号饱和累加](docs/evidence/unsigned_saturation.md) · [SIMD wrapping 与真实 Highway 对照](docs/evidence/wrapping_sums.md) · [u8/u16 饱和 SIMD 与真实 Highway 对照](docs/evidence/saturating_vectors.md) · [饱和 tree 短输入优化与 tiny 开销取舍](docs/evidence/saturating_frontgate.md) · [u16 wrapping 宽累加与短输入取舍](docs/evidence/wrapping_widen.md) · [u8 wrapping 持续向量 SAD 与短输入取舍](docs/evidence/wrapping_bytes_vector.md)

signed saturation / checked 整数树还使用保持相邻配对顺序的 4/8 项固定叶节点，减少递归开销。独立全组合差分、保护页、ARM 实际执行和短输入取舍见 [整数固定叶节点](docs/evidence/integer_tree_leaves.md)；这些局部微基准不代表端到端或跨平台领先。

`minMaxInt(T, src)` 在一次遍历中返回整数切片的 `{ minimum, maximum }`，空切片返回 `null`。接受有符号和无符号的 8、16、32、64 位元素以及仅按元素对齐的输入，无需尾部填充。参见 [Highway 对照与 AVIF 消费证据](docs/evidence/integer_extrema.md)。

## 构建与选择内核

消费包在 `build.zig` 中导入 Zev 的构建 API，并声明公开签名：

```zig
const zev = @import("zev");
const dep = b.dependency("zev", .{ .target = target, .optimize = optimize });
const text = zev.addKernels(b, dep, .{
    .name = "text",
    .source = b.path("src/text_kernels.zig"),
    .target = target,
    .optimize = optimize,
    .mode = .auto,
}, .{ .countStarts = fn ([]const u8) usize });
exe.root_module.addImport("text", text);
```

需要复用选项时，使用 `zev.KernelOptions`。同一组重复注册相同配置会复用模块；不同配置须使用不同 `name` 或 `namespace`。

```zig
const text = @import("text");
const ops = try text.resolve(init.io, .{ .pick = .available });
const n = ops.countStarts("Zig 和 SIMD");
const report = ops.explain(.countStarts, 128);
```

`.auto` 对本机默认或命名 CPU 使用 direct；对受支持平台的标准 baseline，在存在额外候选时使用 runtime。`.runtime` 会拒绝 native、非标准基线、未支持的平台或没有额外候选的配置。实际模式与原因在 `text.Manifest` 中。direct 还可使用 `text.direct.countStarts`，解析不探测 CPU。

裸签名的默认性能策略保留基线。`.available` 显式试用合法候选；发布策略通过清单中的 `cases`、`length_arg`、`requires_len`、`prefer_from` 配置。算法安全下限始终有效，强选也不能绕过。默认候选与控制规则见[完整设计](docs/design.md)。

签名支持 `void`/标准标量结果，以及标准标量与普通连续切片参数。生成器在目标侧核对函数签名，切片内部展开成指针和元素数；注册入口不能返回切片、错误联合或向量。用户显式声明的 `noalias` 保留在公开函数契约中，内部 C 包装不增加该属性。

`resolve` 在初始化阶段执行，返回的计划不分配、不持有指向自身或解析栈帧的指针。多个组可共享 `text.probe(io)` 返回的真实快照，再分别 `resolveWith`。合成特性仅供纯选择器测试使用。

`KernelOptions.object_backend` 可为专用对象选择 `.default`、`.llvm` 或 `.self_hosted`；基线使用消费程序的后端。需要 x86 packed 汇编时可指定 `.object_backend = .llvm`，包含 Debug 优化等级。配置进入注册指纹、`manifest_id` 和 `build_id`；同名不同配置仍须使用不同命名空间。`text.backendFor(profile)` 和 `Plan.explain(...).backend` 从对象导出的只读数据报告实际后端，解释 JSON 还记录 `zig_version`。验证与成本边界见 [对象后端证据](docs/evidence/object_backends.md)。

原版 Zig 0.16 的 x86 Debug 完整程序中，部分 `compiler_rt` 函数包含超出严格通用基线声明的 TZCNT；默认和 LLVM 消费后端的本批产物均被 ISA 审计拒绝，当前不能作为通过基线审计的 Debug 发行证据。编译成功、硬件执行与 ISA 准入分别记录；专用对象仍可选择后端并按其完整 ISA 要求准入。

## 构建与验证

`auditKernelGroups(b, exe, modules)` 审计最终产物中的所有内核组。裁剪后用 `auditKernelGroupsWithOptions(b, exe, modules, .{ .artifact = stripped })`，其中 `exe` 是同一次链接留下的未裁剪符号文件。审计先比较全部运行时 section 的地址、属性和内容，再借助符号核对 ISA 归属；改变代码或数据的文件会被拒绝。额外内核对象明确禁用 LTO，ELF 消费方可独立启用 full/thin LTO。

```sh
zig build test-core --summary all
zig build test-bitmap test-bitmap-memory -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels test-dispatch test-kernels-negative -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels-package -j1 --summary all
zig build test-kernels-archive -j1 --summary all
zig build test-scalar-abi -Doptimize=ReleaseSafe -j1 --summary all
zig build test-workloads test-workloads-audit -Doptimize=ReleaseSafe -j1 --summary all
zig build test-kernels-static-strip -Doptimize=ReleaseFast -j1 --summary all
zig build run
zig build test
```

位图相关改动可先运行 `test-bitmap` 与 `test-bitmap-memory`，分别覆盖逐位参考、范围/回滚和 Linux/macOS 保护页；它们复用完整门禁的源码入口。仅交叉编译时使用 `test-bitmap-compile`，其中 Linux/macOS 同时编译保护页产物并需要目标 libc，其他目标只编译核心测试。目标执行需另行验证。测试范围与复跑记录见 [位图定向验证](docs/evidence/bitmap_validation.md)。

旧原型 API、测试和 Highway 实验保存在 [bench/prototype.zig](bench/prototype.zig) 与[原型说明](bench/README.prototype.md)，供历史对照使用。`zig build install-prototype-bench` 可显式构建旧基准。历史成绩不构成新核心的性能证据。

ICUZ 文本计数、Vort 增量 CRC 与 Hetu BF16 词向量均值的样例和当前证据见 [real_workloads.md](docs/evidence/real_workloads.md)。当前只验证语义、路径和指令合法性，性能对照与校准仍在推进。

同一计数契约的 13 种调用路径已接入真实 Highway/Fearless 对照，采样、冷启动、代码体积和负证据见 [comparison_count.md](docs/evidence/comparison_count.md)。运行 `tools/benchmark_workloads.py` 时提供两个真实源码目录；这些开发期依赖不进入库的运行时。

冻结文档的完整 Plan 复验已完成，当前结果支持保留基线，见 [count_calibration.md](docs/evidence/count_calibration.md)。Wasm 分别生成 scalar/simd128 模块，并验证禁用 SIMD 的宿主在实例化前拒绝 SIMD 模块，见 [wasm_modules.md](docs/evidence/wasm_modules.md)。当前 `release-gate` 使用新库验证；历史命令均带 `prototype-` 前缀。
