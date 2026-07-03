# zev

`zev` 是一个 Zig 0.16 SIMD 封装库原型：目标是用 Zig 的 comptime、`@Vector`、显式 mask 和零成本泛型，提供一个比 C++ Highway 更直接、更少宏、更容易组合的 SIMD API。

## 设计目标

- **零成本抽象**：`Vec(T, lanes)` 只是 `@Vector(lanes, T)` 的薄封装，方法均内联。
- **Highway 风格 descriptor**：`D(T, lanes)` / `FixedD(T, bits)` / `NativeD(T)` 提供 lane type、lane count、vector、mask 的统一标签。
- **无宏 target 选择**：`Native(T)` 使用 Zig/LLVM 对当前 CPU 的 `std.simd.suggestVectorLength`，不可用时自动退化到 1 lane。
- **强类型 mask**：mask 与数据 descriptor 绑定，支持 `select`、`toBits`、`count`、`firstTrue` 等。
- **常用 SIMD 原语**：load/store、partial load/store、算术、饱和/回绕整数运算、比较、blend、reduce、prefix scan、shuffle、interleave、gather/scatter、compress store、cast/bitCast。

## 快速开始

```zig
const zev = @import("zev");

const V = zev.Fixed(f32, 128); // 4 lanes
const x = V.load(input[0..]);
const y = x.mulAdd(V.splat(2), V.splat(1));
y.store(output[0..]);
```

或者使用当前目标推荐宽度：

```zig
const V = zev.Native(u32);
const mask = V.iota(0, 1).lt(V.splat(8));
const selected = V.blend(mask, V.splat(1), V.zero());
```

## Descriptor API

```zig
const D = zev.FixedD(i16, 256);
const V = D.V;
const M = D.M;

const a = D.iota(0, 1);
const b = D.splat(10);
const gt = a.gt(b);       // M
const out = gt.select(i16, a, b);
```

## 构建与验证

```bash
zig build test
zig build run
```

也可以做跨目标 compile-only 检查：

```bash
zig build check-cross
zig build check-release-tag -Drelease-tag=v0.1.0
zig build release-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway
```

## 与 Highway 对比基准

仓库包含一个可复现的对比基准，用来把 `zev` 的 Zig API 与同一组 Highway 风格
C++ kernel 放在同一进程内比较。默认使用 `tools/highway_compat` 中的轻量兼容
shim，便于没有 Highway checkout 时仍能验证 benchmark harness：

```bash
zig build bench -Doptimize=ReleaseFast
```

若要对比真实 Google Highway checkout：

```bash
git clone --depth 1 https://github.com/google/highway.git /tmp/highway
zig build bench -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -- 4096 10 3
```

也可以运行多输入规模矩阵：

```bash
zig build bench-matrix -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway
```

或者运行性能门禁，任一 kernel 的 `highway_over_zev` 低于阈值时失败（默认 0.90，可调到 1.0 做更严格检查）：

```bash
zig build bench-gate -Doptimize=ReleaseFast -Dhighway-path=/tmp/highway -Dbench-min-ratio=0.90
```

输出中的 `highway_over_zev` 为 `Highway 时间 / zev 时间`：大于 1 表示该 kernel
上 `zev` 更快，小于 1 表示 Highway 更快。该基准是功能/性能差距的证据入口，
不是“全面超越 Highway”的证明。

当前实现是可扩展基础版，后续可以继续加入平台特化 intrinsic、运行时 multi-version dispatch、更多 Highway 兼容命名层、benchmark 和更丰富的算法组件。
