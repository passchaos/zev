# Zev：可移植 SIMD 与函数多版本编译

**目标设计，非已发布 API。** 以 Zig 0.16 为实现基线，从零定义接口和语义，不以兼容任何旧接口为约束。正文代码展示拟议用法；[附录](#proof) 是只依赖 Zig 的独立验证程序。

**一份普通 Zig 内核，两种部署方式。** 对已知 CPU 直接编译、允许内联；发布通用二进制时，只为热点内核生成多个机器码版本。运行时在循环外选择，每次处理整段数据。业务调用传切片和标量，不传向量宽度、CPU 型号或分派标签。

Zev 的目的，是让使用它的库更方便地达到 SIMD 的性能极限。所有设计和实现决策先满足正确性，再争取最强的实际性能；宽度、原语、布局、后端和分派策略都按真实调用方及最终机器码验证，不能把可移植实现或更多接口当成性能已经完成的证据。

这里的“最佳”有明确顺序：先保证指令在目标机器上合法、结果满足同一契约、访存不越界；再用实际负载选择最快的合法实现；收益不确定时选更小、更简单的实现。**能执行、值得执行、实际执行过**是三件不同的事。

- [写一个内核](#usage) · [设计取舍](#choices) · [向量与尾部语义](#simd)
- [构建与 ABI](#build) · [硬件准入](#targets) · [运行时选择](#resolve)
- [验证和性能门槛](#evidence) · [落地顺序](#delivery) · [独立验证程序](#proof)

<a id="usage"></a>

## 1. 先看使用者要写的代码

### 1.1 普通 Zig 函数就是内核

```zig
// src/text_kernels.zig
const z = @import("zev");

// 统计非 UTF-8 续字节的数量。仅当输入有效时，它才等于码点数。
pub fn countStarts(bytes: []const u8) usize {
    return z.countIf(u8, bytes, starts);
}

fn starts(comptime D: type, x: D.V) D.Mask {
    return D.ne(x & D.splat(0xc0), D.splat(0x80));
}
```

`countIf` 把 `starts` 当作编译期参数，生成完整向量循环和余项处理。回调只描述每个元素的判定。它既不知道 CPU，也不用为 SSE、AVX、NEON 或尾部各写一份。`D.V` 是 Zig 原生向量，`&` 就是 Zig 运算符。

只做静态编译时，像使用普通 Zig 包一样引入 `zev`，直接调用 `text_kernels.countStarts(bytes)` 即可。**不要求使用多版本构建器。** 反过来，只有标量代码或手写汇编的函数也可以单独使用多版本构建器。

### 1.2 需要一个二进制覆盖多档 CPU 时

```zig
// 消费方 build.zig 的 build(b) 内，target/optimize/exe 已由消费方创建。
const zev = @import("zev");
const dep = b.dependency("zev", .{ .target = target, .optimize = optimize });
const text = zev.addKernels(b, dep, .{
    .name = "text",
    .source = b.path("src/text_kernels.zig"),
    .target = target,
    .optimize = optimize,
    .mode = .auto,
}, .{
    .countStarts = fn ([]const u8) usize,
});
exe.root_module.addImport("text", text);
```

```zig
// src/main.zig
const std = @import("std");
const text = @import("text");

pub fn main(init: std.process.Init) !void {
    const ops = try text.resolve(init.io, .{ .pick = .available });
    const n = ops.countStarts("Zig 和 SIMD");
    std.debug.print("{d}\n", .{n}); // 10
}
```

`addKernels` 返回一个 `*std.Build.Module`，最后一个参数是 `comptime` 导出清单。每个入口只声明一次公开签名，所有版本由编译器核对。生成的 `Plan` 有普通的具名方法，编辑器能补全。没有运行时字符串查找、元组打包、用户手写 `extern` 或全局构造器。

在应用或工作线程初始化时调用一次 `resolve`，把结果保存在上下文中，反复调用 `ops.countStarts(bytes)`。这里显式选择 `.available`，允许试用尚未校准性能的合法版本。准备发布时用[按入口校准的策略](#resolve)。

同一套源码用 `-Dcpu=baseline` 分发，或用 `-Dcpu=native` 在固定部署机上构建；两者的区别由[构建模式](#build)精确定义。编译时决定的 `native` 绝不等于发布后二进制运行所在的任意 CPU。

### 1.3 需要手写热循环时

```zig
// 同一内核文件中的另一个普通函数。返回写入元素数，不触碰 out 的剩余部分。
pub fn satAdd(a: []const u8, b: []const u8, out: []u8) usize {
    const D = z.Block(u8, .native);
    const n = @min(a.len, b.len, out.len);
    var it = D.chunks(n);
    while (it.full()) |c| {
        c.store(out, c.load(a) +| c.load(b));
    }
    if (it.tail()) |t| {
        t.store(out, t.loadOr(a, 0) +| t.loadOr(b, 0));
    }
    return n;
}
```

这里用 `+|` 表示饱和加法。输入可以相互重叠；输出与任一输入的处理范围必须完全相同或不相交，不接受错位重叠。增加这个公开入口只需在清单增加 `.satAdd = fn ([]const u8, []const u8, []u8) usize,`。普通业务优先用组合算法；只有需要控制访存、融合多步计算、保持特定归约顺序时才显式遍历块。

<a id="choices"></a>

## 2. 为什么这样分层

Zev 只有两个面向使用者的入口：**写内核的 `zev` 包，构建内核的 `zev.addKernels`**。前者不依赖 OS 或分派，后者不要求内核使用前者。运行时探测、策略和诊断属于生成模块的支撑代码，不进入向量操作。

- [Google Highway：设计原则](https://google.github.io/highway/en/master/design_philosophy.html)与[快速参考](https://google.github.io/highway/en/master/quick_reference.html)：借鉴描述符、独立 mask、按目标重编译同一算法以及把分派提到外层。Zev 用 Zig 类型函数和独立编译步骤替代反复包含头文件、宏和目标命名空间。
- [Oma](https://github.com/ATTron/oma) 与[作者的设计说明](https://ziggit.dev/t/oma-runtime-simd-dispatch-for-zig/14438)：借鉴单文件注册、每档生成包装、显式解析有类型的函数指针。Zev 不把所有 `pub` 函数自动变成导出，也不把可变的 SIMD 类型放进跨目标签名。
- [Arch](https://baskingspot.dev/arch/) 与[版本记录](https://baskingspot.dev/arch/changelog/)：借鉴用数据描述 CPU 档位、清单校验、生成具名接口、直接编译快路径和指令审计。Zev 默认显式生成调用计划，不依赖 ELF/Mach-O/COFF 启动钩子；只展开受支持的 Zig 类型，不引入通用机器字打包协议。
- [Fearless SIMD](https://github.com/linebender/fearless_simd)：借鉴能力证明与执行边界分离、固定/native 宽度并存、明确的快速/精确数值契约和逐后端差分测试。其 `Simd` token 与 `target_feature` 是 Rust 的实现方式；Zev 用独立目标对象隔离机器码，按入口和输入长度生成调用计划。
- [Zig 0.16 向量](https://ziglang.org/documentation/0.16.0/#Vectors)和[构建系统](https://ziglang.org/learn/build-system/)是实现底座。上述项目是设计参考，不是运行时依赖；消费方无需 C++、外部生成器、编译器补丁或 JIT。

Zev 不做张量框架、任务调度器、GPU 运行时或自动改写任意 Zig 程序的编译器。CPU 多版本解决的是**同一架构、同一 ABI** 下的能力差异。不同架构分别构建；CUDA、Metal 的数据驻留、提交和同步不伪装成一次 CPU 分派。

<a id="simd"></a>

## 3. SIMD 核心：形状在编译期，边界在循环外

### 3.1 一个描述符，三种宽度意图

`z.Block(T, width)` 返回零运行时状态的类型命名空间。首批算术元素为 `u8/i8/u16/i16/u32/i32/u64/i64/f32/f64`。所有显式宽度的单位统一为**元素数**，不混用位、字节和 lane。

- `.native`：针对**当前编译对象**，以 `std.simd.suggestVectorLength(T) orelse 1` 为起点。首版取不超过该建议且总宽不超过 512 bit 的最大二次幂，最小 1。它是可解释的默认值，不是硬件承诺。
- `.{ .cap = 8 }`：不超过 native 与给定上限的最大二次幂。适合混合精度、减少寄存器压力或只处理小块。上限为零是编译错误。
- `.{ .fixed = 4 }`：恰好 4 个逻辑元素，适合协议块、像素、矩阵微块。首版接受 1–64 的二次幂；编译器可以拆成多条指令或标量。**不因指定 fixed 而扩大可执行的指令集。**

`D.T`、`D.N`、`D.V = @Vector(D.N, T)`、`D.Mask` 分别表示元素、逻辑宽度、值和条件。`D.Mask` 绑定描述符，比较产生它；布尔代数、`select`、`count`、`first` 不泄露物理表示。只有显式 `toBits` 才承诺 lane 0 对应低位，越过 `N` 的位为零。`D.rebind(U)` 保留元素数，`D.repartition(U)` 保留总位宽；不整除或结果超出支持范围时编译失败。

算法层先提供 `map`、`zip`、`countIf`、`findFirst`、`filterInto`。回调必须是可内联、逐 lane 独立的编译期函数；不能依赖调用次数、lane 号或块宽。尾部根据目标使用同一回调的较窄块或单 lane 实例；需要跨 lane 操作时用显式块循环。算法不分配，输出和临时空间由调用者提供。

- `map` / `zip` 对等长输入输出逐元素变换，长度错误在写入前返回 `error.LengthMismatch`。允许输出完全覆盖某一输入，不允许部分重叠。
- `countIf` 返回命中数，`findFirst` 返回最小命中下标或 `null`。谓词对 `D.V` 返回 `D.Mask`。
- `filterInto` 以原顺序把命中元素写入不重叠的输出，返回 `{ consumed, written }`。空间不足时停在第一个无法写出的命中元素**之前**，从 `src[consumed..]` 重试不丢数据、不重复写入；全部处理完时 `consumed == src.len`。
- `expandBitmapInto(T, src, bitmap, bit_offset, dst, fill)` 按字节低位优先读取 `dst.len` 个位。每个置位消费一个紧凑输入，未置位写入 `fill`，保留位模式。源可以与输出不相交，也可以是输出的精确前缀。实际使用的位图字节必须与输出不相交。函数在写入前检查位图范围、输入元素数和重叠。源和输出都为空时直接成功。
- `compressBitmapInto(T, src, bitmap, bit_offset, dst)` 按字节低位优先读取 `src.len` 个位，稳定地复制选中元素，保留位模式。返回值是写入数，目标剩余容量保留原内容。实际写入前缀可以从源起点开始，也可以与源不相交。该前缀还必须与使用的位图字节不相交。所有源元素须初始化且可读。函数在写入前检查位图范围、容量和重叠。空源直接返回零。

### 3.2 把尾部安全变成 API 的性质

`D.chunks(n)` 只保存长度和当前位置，不保存指向自己的指针。`full()` 在 `n - i >= D.N` 时返回一个完整块并推进；结束后 `tail()` 最多交付一次剩余的 `1` 到 `D.N - 1` 个元素。`n=0` 时两者都不访存。完整块和尾块是不同的类型，完整块循环除循环上界外没有额外的尾部判断、动态 mask 或 CPU 探测。

- 完整块 `load/store` 只要求元素对齐。更强对齐必须由单独接口与前置检查证明，不能用未经验证的 `@alignCast` 换取性能。
- 尾块提供 `loadOr(src, fill)`、`store(dst, v)`、`active()`、精确交错访存和有效长度。只读写有效元素，**禁止先越界整向量读取再 blend**，也不得回写相邻字节。无硬件无故障掩码访存时退到精确的较窄向量、长度拷贝或标量。
- `fill` 只能保证读取安全，不能消除后续运算。比如除法的无效分母不能补零；计数和极值必须排除无效 lane。`select` 是值选择，不是短路控制流。
- `compressStore` 按源 lane 顺序恰好写入命中数；`gather/scatter` 以元素下标为单位，失活 lane 不求地址。允许重复下标的 scatter 按 lane 升序提交，后者覆盖前者；可证明互异时才允许无序实现。需要 padding、互异或更强对齐的快速操作必须另起显式名字。

`loadInterleaved(channels, src)` 与 `storeInterleaved(channels, dst, values)` 在连续帧与 `[channels]D.V` 之间转换，支持 2/3/4/8 个通道。使用 `Full`/`Tail` 时，遍历长度、offset 和 len 都按帧计；输入输出切片按元素计。尾部 `loadInterleavedOr` 的 fill 按通道提供，`storeInterleaved` 只写有效帧，均无需 padding。实现和真实库对照见 [interleaved.md](evidence/interleaved.md)。

### 3.3 运算契约比目标宽度更稳定

- 直接使用 Zig 的 `+%`、`+|` 等明确回绕/饱和意图。整数归约明确累加类型及溢出规则；普通 `+` 不被重新解释为回绕。混合精度提升、截断、饱和窄化和位重解释分别命名。
- 浮点默认严格，普通乘加和显式 `@mulAdd` 不可互换。`sumOrdered` 从正零按下标递增累加；`sumTree` 每轮相邻配对相加，奇数个时最后一项原样进入下一轮，空输入返回正零。两种顺序都不依赖 lane 数。允许其他重排或近似的入口必须单独声明误差准则。不同 ISA 不得暗中改变舍入、NaN、符号零、极值并列规则或进程浮点环境。
- 以 `argmax` 为例，若要求分数逐位等于参考实现，返回相同下标仍不够。以 `countStarts` 为例，补零的无效字节也会被识别为起始字节，因此计数必须与有效掩码相交，或逐个处理余项。
- 算法作者可在**内核内部**调用目标专用 Zig、intrinsic 或汇编。通用操作先有标量语义，再做 `@Vector` 实现，最后用实测支持专用替换。文档标明后端是直接指令、组合操作还是逐 lane 模拟，不能把存在函数名当作硬件加速。

首批额外原语与直接 ISA 接口见 [intrinsics 清单](intrinsics.md)。直接指令入口在编译期核对当前对象的架构与必需特性；通用发行模式还须经过真实硬件探测与运行时计划。可移植位运算、重排和显式浮点操作与直接 ISA 指令分别标注实现方式，分别验证。

<a id="build"></a>

## 4. 多版本构建：按内核组编译，按入口选择

### 4.1 构建模式

`addKernels(b, dep, options, comptime api)` 生成一个模块。`name` 标识内核组，`source` 是源码入口，`target` 和 `optimize` 与消费目标一致。**部署基线**是整个程序运行所需的最低 CPU 能力，包含启动代码、分派器、公共依赖和 fallback。它可以已经包含 SSE2 或 NEON，并不等于标量。

- `.direct`：在消费目标中直接导入源码，生成可内联的普通方法。`resolve` 不探测、不建表；也可使用 `text.direct.countStarts(bytes)`，不需要 `std.Io`。
- `.runtime`：要求明确的部署基线，生成基线和额外的内核对象。首版仅接受目标的标准 baseline、无额外全局特性与已支持的探测平台。若传入 native、手动抬高的基线或整个组没有可构建的额外候选，构建报错并指出原因。不得把 native 主程序加上标量入口当作通用二进制。
- `.auto`：按构建查询而不是构建机探测结果决定。显式 baseline 或 Zig 对显式跨目标选择的默认 baseline，在有合法候选和探测后端时用 runtime；本机默认、命名 CPU、无候选或未支持的目标用 direct。报告实际模式和原因。已决定构建的候选若失败，不能悄悄改成 direct。

`direct` 始终指本次消费目标编译的普通实现。在 runtime 构建中它也是保底路径。已知设备的静态特化可在内核内用 `comptime` 读取 `builtin.cpu`；runtime 专用的候选列表不会在 direct 模式构造任何表。

### 4.2 为什么必须有一份类型清单

Zig 的 `pub` 表示可见，不表示愿意为每档 CPU 发布一个 ABI 符号。清单是**导出白名单、公开签名和选择策略的唯一输入**。每个字段的值是普通函数类型，或者带 `signature` 与 `cases` 的配置（见 §6）。构建器只反射清单，不解析 Zig 源码文本、不在构建机执行目标内核、不要求所有辅助函数都满足 C ABI。

生成模块保留 Zig 切片接口。每个目标对象的包装层在 `comptime` 用 `@TypeOf` 验证具体实现与重建的目标签名完全一致，包括切片的 `const`；名称不存在、泛型未实例化、参数不符均在构建时拒绝，报告内核名、档位和预期/实际类型。

首版跨对象 ABI 刻意小：

- 允许 `void` 返回、标准 8/16/32/64 位整数、`usize/isize`、`f32/f64` 标量参数与结果，以及这些标量的普通连续 `[]T`、`[]const T` 参数。切片按参数顺序分别展开成 `[*]T` 或 `[*]const T` 加 `usize` **元素数**。零长度不解引用。`usize` 在目标侧解释，不固化为构建机位数。
- 拒绝向量、mask、切片返回、非标准对齐、哨兵、错误联合、可选值、任意聚合、Zig 函数指针、未绑定泛型和变参。需要复杂结果时写入调用方切片，返回数量或状态，外层普通 Zig 函数恢复错误类型。约束只作用于注册的入口。
- 包装层使用 `callconv(.c)`，并非让调用方改用 C。这里的 C ABI 是**内部对象协议**，不是承诺长期稳定的外部 FFI。切片别名关系不得被生成器擅自加强为 `noalias`。

例如 `countStarts` 的生成结果等价于下面的片段。`symbol` 是同一清单生成的唯一名称，`impl` 是该档单独编译的内核模块：

```zig
// 特化对象内部
fn entry(p: [*]const u8, n: usize) callconv(.c) usize {
    return impl.countStarts(p[0..n]);
}
comptime {
    @export(&entry, .{ .name = symbol });
}
```

```zig
// 基线侧；解析阶段选中后保存在 Plan，对外仍接收 []const u8
const Entry = *const fn ([*]const u8, usize) callconv(.c) usize;
const candidate = @extern(Entry, .{ .name = symbol });
```

### 4.3 构建器的具体责任

1. 从清单生成规范化入口、每个入口的候选和目标查询。按相同源码、选中入口集合及编译配置合并工作；同档多个函数共用一个对象。只构建声明需要的组合，避免所有算法乘所有 CPU。重复注册相同配置复用节点，同名不同配置拒绝或要求不同命名空间。
2. 基线实现只导入一次。每个额外档位复制部署目标查询，保留 OS 版本、ABI、对象格式、指针宽度、PIC 和必要的链接选项，替换 CPU 模型与增减特性，调用 `b.resolveTargetQuery`。不要继承构建机的 `native` 特性。
3. 用 `b.addWriteFiles` 生成狭窄的包装源码、计划模块和清单；`b.createModule` 为每个编译步骤构造该档的导入图，包含按同一目标配置的 `zev` 和用户依赖。不要让变体导入消费方根模块、分派器或另一个档位。同一编译单元内共享同一文件的模块身份；不同档位通过独立的 `b.addObject` 编译同一源码，不复制业务文件。
4. 每档只导出需要的符号，用 `Module.addObject` 链接到生成模块。符号包含包/实例命名空间、组名、入口、ABI 版本、规范签名和档位的稳定标识。显式强引用，缺对象就链接失败；不依赖弱符号空值、链接顺序或构造器。两个同名内核组共存、静态库重复嵌入与裁剪必须有链接测试。
5. 禁止跨 ISA 的不受控 LTO/内联。额外对象不含启动逻辑、可变全局状态或重复的应用运行库；Debug/ReleaseSafe 的失败路径也要链接验证。公共助手若要特化，在同一档重新编译；跨对象调用只能经过已核对的边界。
6. 对象缓存键包括源码与传递依赖、导出签名、生成器与 Zig 版本、后端、目标和完整特性集合、优化及浮点选项。计划缓存键再加入选择规则和各对象标识。只改性能分界不重编内核体。最终 `build_id` 关联计划、对象、链接配置和运行时选择报告。

<a id="targets"></a>

## 5. 先回答“这份机器码能不能运行”

### 5.1 不把向量宽度当作 CPU 能力

每个 `Profile` 是一份可审核的数据，分别描述：

- `id, arch, os, abi`：符号身份和适用范围；
- `model, add, sub`：传给 Zig 的 CPU 模型和特性增减；
- `need_isa, need_os, scope`：执行所需的指令、OS 状态以及保证的有效范围；
- `width_hint`：只影响实现策略的宽度提示，不能授权执行。

构建器用目标模型加上特性依赖闭包，区分会改变合法指令的特性与仅影响调度的调优项。`need_isa` **不得小于**代码生成器获准使用的可执行特性集合，手写汇编和额外依赖的要求也要合并。不能只看内核显式调用的 intrinsic。无法分类的新增特性不允许自动发布；清单只能加严，不能手动删掉隐含依赖。每个对象和最终产物还要做指令审计。

例如 Zig 0.16 中，`x86_64_v3` 不只是 `avx2`，还包括 BMI、BMI2、F16C、FMA、LZCNT、MOVBE 及低档依赖等；`x86_64_v4` 的 CPU 模型甚至带 `prefer_256_bit` 调优项。**档位不是 lane 数，也不是速度排名。** 当通用模型要求太多时，可从 baseline 只添加所需特性生成一个更窄的专用档。

### 5.2 目标策略

- **x86-64**：首批支持 Linux 的 baseline 与 `x86_v3`。`x86_v2`、`x86_v4`、`x86_v4_vpopcntdq`、仅添加 PCLMUL 或 SSE4.2 的专用档按需注册。v4 不能推出 VPOPCNTDQ；支持 AVX2 也不代表支持完整 v3。先查 CPUID 叶范围与所需指令位。仅在 XSAVE、OSXSAVE 和 AVX 位均成立后才调用隔离的、禁止内联的 `XGETBV(0)` 探测函数。要求 AVX 时验证 XMM/YMM 状态（`(XCR0 & 0x6) == 0x6`），AVX-512 还要求 opmask 和 ZMM 状态（`(XCR0 & 0xe6) == 0xe6`）。不满足或读不到时拒绝该档，不靠执行指令捕获异常。
- **AArch64**：首批覆盖 Linux、macOS。部署基线取 Zig 对具体 OS 的解析值，不硬编码为“所有 ARM 都只有 NEON”。Linux 查 HWCAP/HWCAP2，macOS 用对应的 `sysctl` 能力项；按内核需求选择 DotProd、I8MM、FP16 等，不把它们排成线性等级。特性已被基线覆盖且实现相同时不复制对象。
- **SVE/SVE2 与 RVV**：按能力、OS 许可及实际向量长度单独建模。`@Vector(N,T)` 的 `N` 是编译期常量，不能用猜测的 256/512 bit 冒充硬件 VL。首版保留固定宽度实现。真正可伸缩的后端须在内核内按实际有效 lane 推进，借助后端支持、专用对象或汇编，不能把无固定尺寸的值塞进 `D.V`。参见 Linux 的 [SVE 线程状态](https://docs.kernel.org/arch/arm64/sve.html)与 [RISC-V V 控制](https://docs.kernel.org/arch/riscv/vector.html)。
- **Wasm**：分别产出标量和 `simd128` 模块，由宿主在实例化前选择。不支持 SIMD 的引擎可能在验证阶段就拒绝整个 SIMD 模块，模块内分支不能代替这一选择。
- **其他目标**：先支持 direct 和单 lane 语义。Windows 等平台分别验证探测、符号与链接后再开放 runtime。交叉编译成功、模拟器能执行和硬件性能合格是三个独立状态。

### 5.3 探测必须能解释失败

`builtin.cpu` 只描述当前编译对象。`std.zig.system.resolveTargetQuery(io, .{ .cpu_model = .native })` 可辅助识别宿主，但 Zig 0.16 的 x86 探测会补全模型的特性依赖。**构建侧可以向下展开需求，运行侧不能向下推测权限。** 例如虚拟机报告 AVX 却屏蔽 SSE4.2 时，不能根据 Zig 的 AVX 依赖关系把 SSE4.2 补回 `usable_isa`。运行侧仅纳入部署基线和经平台接口独立确认的事实，每项记录 `yes / no / unknown` 及来源。未知只会减少候选。

只缓存调度范围内所有 CPU 共同保证的能力。对异构核心、可变线程亲和性或每线程向量状态，无法保证共同支持就退回基线。依赖线程 VL 的专用计划只能在绑定线程且 VL 不变时使用；程序改变亲和性、许可或 VL 后必须重新解析。库不修改系统的向量状态，也不在信号处理器或实时回调中首次探测。

Linux x86 的探测范围是整个在线 CPU 集合。单线程绑核不会把单个 CPU 的能力变成整个范围的保证。在线集合必须覆盖读取到的每个 CPU，并在探测前后保持一致。探测或线程绑定失败时，快照只保留编译基线和失败原因。在线 CPU 集合改变后，调用方须重新 `probe` 和 `resolveWith`，或直接重新 `resolve`。已发布 Plan 的调用路径无需轮询亲和性或在线集合。

基线是部署承诺，不是最后一次检查后才获得的能力。若主程序本身按过高的 `-Dcpu` 构建，就可能在进入 `resolve` 前失败；任何库都无法把这样的二进制降级。

<a id="resolve"></a>

## 6. 再回答“这次调用选哪个实现”

### 6.1 按入口声明策略

简写的 `fn (...) R` 在 x86-64 通用发行模式下请求**编入** `x86_v3` 与基线，在 AArch64 上默认仅使用基线。编入不等于默认启用。裸签名没有性能分界，默认 `resolve(io, .{})` 只走基线；§1 的 `.pick = .available` 可以在校准期间直接试用合法档位。给出明确的 `cases` 后，即可用同一个 `resolve(io, .{})` 部署选择策略。

例如把 §1 的 `countStarts` 条目换成下面的配置。`64` 与 `4096` 只是说明分派算法的示例分界，不是实测建议：

```zig
const api = .{
    .countStarts = .{
        .signature = fn ([]const u8) usize,
        .length_arg = 0,
        .cases = .{
            .{ .profile = .x86_v4, .prefer_from = 4096 },
            .{ .profile = .x86_v3, .prefer_from = 64 },
        },
    },
};
```

`cases` **替换**默认额外候选，声明顺序即优先级；基线始终隐含在末尾。每个 case 默认用同名函数重新编译。可加 `.entry = "countSpecialized"` 指向同文件中同签名的另一种算法，解决仅更换宽度不能自动得到专用指令的问题。其他架构的 case 在构建时剔除。未知档位、同一入口重复注册同档位、缺失基线、签名不符均应拒绝。

`length_arg` 是从 0 开始的切片参数下标，长度单位是该切片的元素数。为避免调优器放宽安全条件，两个长度的含义严格分开：

- `requires_len` 是算法的**安全下限**，默认 0。即使强选、校准、直接差分测试也不能绕过。例如某实现无条件先读 128 个字节，对于 `[]const u8` 就必须声明至少 128，并在入口内断言。
- `prefer_from` 是**性能分界**。缺失表示没有启用建议，`0` 表示所有安全长度都推荐。默认 `.pick = .planned` 仅使用给出该值的候选；显式 `.available` 忽略性能分界，仍保留安全下限。
- 任一值非零时必须声明 `length_arg`；`prefer_from < requires_len` 时以安全下限为准。形状、跨度、别名或数据依赖的复杂选择由算法自己的 Zig 代码处理，首版不设计通用规则语言。

### 6.2 一个纯选择器，一个可执行计划

构建器提供 `Manifest`，探测器提供 `Host`，调用方提供不能放宽安全条件的 `Policy`。每个内核独立执行以下算法：

```text
resolve(kernel, host, policy):
    legal = 按声明顺序保留满足以下全部条件的 case：
            已编入并链接，且 arch/OS/ABI 匹配
            且 need_isa ⊆ host.usable_isa，need_os 已被确认
            且作用域、数值契约、策略限制全部满足
    若该入口要求指定档位：
        在 legal 中找不到则返回 UnavailableProfile
        只保留该档位，start = requires_len
    否则若 pick == planned：
        去掉缺少 prefer_from 的 case，start = max(requires_len, prefer_from)
    否则：start = requires_len
    cuts = sorted_unique({0} ∪ {c.start | c ∈ legal})
    每个 cut 选择 legal 中第一个 start <= cut 的 case，否则选 base
    合并相邻且入口相同的区间，返回按长度递增的路由

call(plan, n):
    找到起点不大于 n 的最后一个区间，只调用其入口一次
```

对上面的清单用 `.planned`，在 v4 且 OS 状态完整的主机上得到 `[0,64) → base`、`[64,4096) → v3`、`[4096,∞) → v4`；若缺少 ZMM 状态但 v3 可用，后两个区间合并。若 v3 也不可用，全域走 base。相同主机上的另一个内核可以完全不用 v4。

再看一个专用算法：假设字节内核只有一个额外候选，`requires_len = 128`、`prefer_from = 512`。在硬件允许时，127 字节始终走 base；128 到 511 字节只有 `.available` 或指定该档位才进入专用代码；从 512 字节起默认策略也会选它。若硬件不允许，前两种普通策略都退回 base，显式要求该档位则在解析时失败。

**性能约束**：

- direct：编译期去掉探测、表和间接调用。runtime 无长度条件时仅一个预解析的有类型函数指针；有长度条件时按编译期已知的候选数生成小型分支树，区间数最多为候选数加一。短输入保底路径允许直接内联。内循环中不探测、不选版本、不查字符串、不分配、不加锁。
- `text.resolve(io, policy)` 是一次冷启动操作。多个内核组可以在同一执行范围内共享 `text.probe(io)` 的真实快照，再分别 `resolveWith(host, policy)`。探测器是生成模块引用的共享模块，不依赖向量 API。默认不读取环境变量，不强制进程全局单例。探测失败默认使用基线并记录原因；要求特定档位却不满足时显式返回 `error.UnavailableProfile`。
- `Plan` 由调用方持有，固定大小，按值返回。热数据为函数指针和边界值；冷数据按候选保存拒绝原因、探测来源和静态元数据索引。方法接收 `*const Plan`。不保存指向自身字段、解析栈帧或临时清单的指针，不需 `deinit`。同一适用范围内可安全复制、只读共享；发布给其他线程由调用方同步。
- `Policy` 的 `deny` 按档位 ID 禁用额外候选，`require` 按入口指定唯一候选。例如 `.{ .require = .{ .countStarts = .x86_v3 } }` 在 direct、未编入、被禁用或硬件不支持时都报 `error.UnavailableProfile`。要求特定版本时，其最低长度以下仍执行基线。测试可向**纯选择器**传入合成特性，输出仅是路由 ID，不返回机器码指针。生成可执行计划只接受真实探测；配置、环境变量和测试夹具均不能冒充 CPU。

### 6.3 可观测性不进入热点

`ops.explain(.countStarts, n)` 用与调用相同的路由和冷数据返回结构化记录，不重新探测。它只回答“会选什么”。实际调用证据由单独的测试构建在入口记录，发布构建不插入计数器。诊断渲染写入调用方提供的 writer。

```json
{
  "schema": "zev.dispatch/1",
  "kernel": "text.countStarts",
  "mode": "runtime",
  "target": "x86_64-linux-gnu",
  "floor": "baseline",
  "length": 8192,
  "compiled": ["base", "x86_v3", "x86_v4"],
  "eligible": ["base", "x86_v3"],
  "rejected": [{"profile": "x86_v4", "reason": "os_state_missing", "detail": "zmm"}],
  "selected": "x86_v3",
  "observed": null
}
```

示例为合成数据。真实报告另带 `build_id`、各档 `need`、探测来源、禁用项和后端。原因码至少区分 `not_built`、`isa_missing`、`os_state_missing`、`probe_unknown`、`scope_mismatch`、`disabled`、`below_required_length`、`below_preferred_length`、`unplanned`、`lower_priority`。入口是否被执行、是否使用预期指令、是否更快，分别由路径测试、反汇编和基准回答，不能互相替代。

<a id="evidence"></a>

## 7. 验收：先等价，再看机器码，最后谈收益

### 7.1 合法性与正确性

1. **构建负例**：错误签名、跨边界向量、相同包两次嵌入的符号冲突、遗漏对象、非法部署基线和未知特性必须有可定位的失败。另测同一源码在多个独立编译步骤、静态库与最终可执行文件中正确链接。
2. **选择器**：对 §6 的每个分界测 `n-1/n/n+1`，并测 `0`、`usize` 最大值、缺单个必需特性、OS 未开启、探测失败、禁用和强选。性质：永不选未构建或不合法的档位；减少能力不会激活需要已删除特性的代码；没有可用额外版本时普通策略返回 base，强选报错。
3. **逐档差分**：独立标量实现作为 oracle。只对真实可用且满足 `requires_len` 的输入直调专用入口；更短的输入只测试 `Plan` 正确回退。覆盖所有尾长、元素对齐但非向量对齐的起点、跨页末尾、空切片、稀疏/全真/全假 mask、重复 scatter 下标和契约允许的原地操作。用保护页查越读，前后哨兵查越写。按入口的浮点规则测 NaN、无穷、次正规数、正负零、舍入与消去误差。
4. **指令隔离**：对基线入口、探测器、所有可达帮助函数和专用对象做符号级反汇编检查；指令需求不得超过声明，基线不能漏入更高档指令。`XGETBV` 探测函数单独审计，验证每个调用点都先经过 §5 的守卫，不豁免整个探测器。加一个故意低报特性的负例验证检查器会失败。仅查寄存器宽度不够；归属不明的代码标为未验证。检查最终链接结果，覆盖不同优化等级、裁剪及 LTO 配置。
5. **执行证据**：至少在基线受限环境和支持额外档位的环境验证真实命中及回退。QEMU/Wasmtime 可作行为验证；交叉编译不算执行，模拟器结果不算硬件吞吐。未运行的目标标 `not_run`，不能算通过。

### 7.2 有效的性能对照

对每个候选分开测：基线直调、相同特化对象直调、预解析的 `Plan`、冷启动解析、相同目标的静态优化版、真实 Highway 的静态与动态版本。直调与分派比较保持内核体、ABI 和内联边界可比；另测允许内联的最佳静态版。Oma/Arch 的对照使用相同函数体和可比的编译器，版本不同须单列。兼容 shim 不构成 Highway 的性能证据。

记录编译器/后端、CPU/OS、构建参数、档位、输入分布、缓存状态、真实命中、校验结果、编译时间和 `.text` 增量。覆盖极短输入、分界两侧、L1/L2 驻留和大于末级缓存的数据。预热后交错 A/B，报告中位数、尾延迟、样本与配对区间；单独计量冷启动，不把首次探测摊进所有调用。可用 Harnessz 承载采样和归档，不让它成为 Zev 的运行时依赖。

离线校准只改变候选的顺序、启用状态和 `prefer_from`。用一批输入拟合区间，再用未参与拟合的真实调用分布复验包含分派开销的完整计划。若不同机器的赢家不一致，优先给出按部署场景区分的清单，而非启动时悄悄跑基准。禁止为了赢基准而改动 `requires_len`、数值契约或参考输出。

**默认策略的首轮准入建议**（待硬件校准，不是成绩）：先满足所有正确性与指令隔离要求。使用冻结的调用长度分布比较总耗时，新策略相对当前最优合法对照的配对加速比 95% 置信区间下界应大于 1；不得在任何预先指定的关键负载上出现可重复的超过 3% 的退化。记录体积和构建时间，超出消费方预算或证据不足时不提升为默认。没有稳定赢家就保留更简单的路径。

### 7.3 用真实工程检验抽象

以下路径相对 Project-Z 项目集合，仅作可复核的工作负载参考，不是构建依赖。

- **ICUZ `countCodepoints`**：用 §1 的字节判定验证 mask、尾部及非对齐输入。对照标量与手写固定宽度，不能把计数基准变成 UTF-8 校验基准。
- **Vort 校验和**：PCLMUL 与 SSE4.2 是独立能力；IEEE CRC-32 与 CRC-32C 是不同函数，不能互为回退。用前者的 128 字节最小输入要求验证档位与长度双重选择、增量更新和硬件路径确实命中。
- **Hetu 的词向量均值**：跨列向量化，保持每列 token 的 `f64` 累加顺序及最终 BF16 舍入。用有抵消的输入逐位比较完整列和尾列。不同宽度不能改变参考结果。
- **反例也要保留**：Vort 的 Huffman 解码实验中，指令变宽并未带来可靠吞吐提升。将这类查表密集函数作为负对照，验证库能只保留一个版本，而不是强迫所有函数多版本化。

对应源码和实验记录：`icuz/src/unicode/scalar/root.zig`、`vort/src/checksum.zig`、`hetu/src/runtime/decision/clef/lexical.zig`、`vort/docs/performance/runtime-cpu-dispatch-pilot.md`。

<a id="delivery"></a>

## 8. 落地顺序

1. **先打通一个纵向样例**：`countStarts` 的标量 oracle、`Block`、`countIf`、切片 ABI、基线和 v3 对象、显式 `resolve`、`explain`。让外部 Zig 包可以直接使用，不依赖 Zev 仓库里的相对路径。
2. **补齐分派可信度**：把纯选择器、特性闭包、反汇编检查、失败回退、长度策略和跨库链接纳入 CI。用 Vort 风格专用入口验证非线性的特性组合；在 AArch64 Linux 和 macOS 上分别核对真实基线。
3. **按应用收益扩展原语**：优先补尾部、mask、变宽窄化、压缩、重排、归约和访存。每个新操作必须说明标量语义、未命中 lane 的行为、后端成本和至少一个实际调用方。
4. **按证据开放新平台**：再扩展 AVX-512 子集、SVE/RVV 专用对象和其他 OS。每个平台独立给出能构建、能执行、已校验指令、已验证收益四个结论。

交付的判断标准是：调用者能写普通 Zig，能够知道发行二进制在某台机器上为何走某条路径，并能在不改业务函数的前提下撤掉一条没有收益的优化。

<a id="proof"></a>

## 附录：在原版 Zig 上验证多对象边界

把以下三个文件放在一个空目录，在该目录用 Zig 0.16 执行 `zig build`。它把一份源码分别按本机 OS 的 baseline 和 native 编译，链接两个名字不同的入口，在**构建机上**逐个与标量结果比较。两种配置可能生成相同指令；这里验证的是编译、链接、参数传递和尾部行为，不是速度或分派探测。

`zig build -Dx86-link` 改为交叉编译并链接 `x86_64-linux-musl` 的 baseline 与 v3，只验证链接。**此实验故意直接调用两份代码，没有做硬件准入；不得分发或在不支持相应特性的机器上执行。** 产品实现必须使用 §5–6 的选择器。

**`build.zig`**

```zig
const std = @import("std");

pub fn build(b: *std.Build) void {
    const cross = b.option(bool, "x86-link", "Link x86-64 baseline + v3 only") orelse false;
    const base: std.Target.Query = if (cross)
        .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl, .cpu_model = .baseline }
    else
        .{ .cpu_model = .baseline };
    const exe = b.addExecutable(.{
        .name = "link-proof",
        .root_module = b.createModule(.{
            .root_source_file = b.path("main.zig"),
            .target = b.resolveTargetQuery(base),
            .optimize = .ReleaseFast,
        }),
    });
    for ([_][]const u8{ "proof_base", "proof_alt" }, 0..) |name, i| {
        var query = base;
        if (i != 0) query.cpu_model = if (cross)
            .{ .explicit = &std.Target.x86.cpu.x86_64_v3 }
        else
            .native;
        const opts = b.addOptions();
        opts.addOption([]const u8, "symbol", name);
        const mod = b.createModule(.{
            .root_source_file = b.path("leaf.zig"),
            .target = b.resolveTargetQuery(query),
            .optimize = .ReleaseFast,
        });
        mod.addOptions("config", opts);
        exe.root_module.addObject(b.addObject(.{ .name = name, .root_module = mod }));
    }
    if (cross) {
        _ = exe.getEmittedBin();
        b.default_step.dependOn(&exe.step);
    } else {
        b.default_step.dependOn(&b.addRunArtifact(exe).step);
    }
}
```

**`leaf.zig`**

```zig
const std = @import("std");

fn countStarts(bytes: []const u8) usize {
    const n = std.simd.suggestVectorLength(u8) orelse 1;
    const V = @Vector(n, u8);
    const mask: V = @splat(0xc0);
    const cont: V = @splat(0x80);
    var count: usize = 0;
    var i: usize = 0;
    while (bytes.len - i >= n) : (i += n) {
        const x: V = bytes[i..][0..n].*;
        count += std.simd.countTrues((x & mask) != cont);
    }
    for (bytes[i..]) |x| count += @intFromBool((x & 0xc0) != 0x80);
    return count;
}

fn entry(ptr: [*]const u8, len: usize) callconv(.c) usize {
    return countStarts(ptr[0..len]);
}

comptime {
    @export(&entry, .{ .name = @import("config").symbol });
}
```

**`main.zig`**

```zig
const std = @import("std");
const Entry = *const fn ([*]const u8, usize) callconv(.c) usize;
const base = @extern(Entry, .{ .name = "proof_base" });
const alt = @extern(Entry, .{ .name = "proof_alt" });

pub fn main() !void {
    var input: [192]u8 = undefined;
    for (&input, 0..) |*p, i| p.* = @truncate(i * 37);
    for (0..64) |offset| {
        for (0..130) |len| {
            const s = input[offset..][0..len];
            var expected: usize = 0;
            for (s) |x| expected += @intFromBool(x < 128 or x >= 192);
            if (base(s.ptr, len) != expected) return error.BadBase;
            if (alt(s.ptr, len) != expected) return error.BadAlt;
        }
    }
    std.debug.print("8320 inputs matched both objects\n", .{});
}
```
