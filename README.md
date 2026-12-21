# zev

可移植 SIMD 与函数多版本编译库，使用 Zig 0.16。完整接口与验收要求见[目标设计](docs/design.md)，当前交付证据见[实现清单](docs/implementation.md)。

实现正在按目标设计推进。当前核心提供 `Block`、独立 mask、安全尾部、组合算法和顺序固定的归约；`addKernels`、硬件探测和运行时计划尚未交付。

额外原语与直接 ISA 接口见 [intrinsics 说明](docs/intrinsics.md)。可移植层包含位计数、移位/旋转、宽化、饱和、重排和显式浮点操作；直接接口目前包含 x86 PCLMULQDQ 与 AArch64 UDOT/SDOT。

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

`D.V` 是 Zig 原生向量，向量宽度在编译期决定。组合算法在完整块中使用目标推荐宽度，在尾部使用同一回调的单元素实例。该示例统计非 UTF-8 续字节；只有输入有效时才等于码点数。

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

`map`、`zip` 在写入前检查长度；`filterInto` 返回 `{ consumed, written }`，输出容量不足时停在第一个无法写出的命中元素之前。回调必须逐元素独立，不能依赖调用次数或向量宽度。

浮点 `sumOrdered(T, src)` 按下标从正零累加，`sumTree(T, src)` 每轮相邻配对，奇数尾项原样进入下一轮。整数使用 `sumOrderedAs(T, Acc, src, overflow)` 或 `sumTreeAs`，明确累加类型与 `.checked`、`.wrapping`、`.saturating` 规则。

## 构建与验证

```sh
zig build test-core --summary all
zig build run
zig build test
```

旧原型 API、测试和 Highway 实验保存在 [bench/prototype.zig](bench/prototype.zig) 与[原型说明](bench/README.prototype.md)，供历史对照使用。`zig build install-prototype-bench` 可显式构建旧基准。历史成绩不构成新核心的性能证据。
