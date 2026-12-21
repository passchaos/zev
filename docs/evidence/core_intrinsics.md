# SIMD 核心与首批 intrinsics 验证

本批基于原版 Zig 0.16.0，在 AArch64 macOS 上验证。实际使用工具链 `/Users/bytedance/Temp/zig-aarch64-macos-0.16.0/zig`；命令中的 `zig` 指该二进制。当前证据只覆盖本批核心和直接指令，不证明多版本构建、运行时探测或完整目标设计已经交付。

## 实际执行

| 检查 | 结果 |
|---|---|
| ReleaseFast 核心 | 21/21 通过 |
| Debug 核心基础语义 | 16/16 通过；加入第一批原语后 19/19 通过 |
| Debug/ReleaseFast 保护页 | 各 1/1 通过 |
| ReleaseFast 包导入与消费方 demo | 各 1/1 通过 |
| native 直接指令 | AArch64 UDOT/SDOT 标量差分通过；x86 测试跳过 |
| 核心编译负例 | 8 个预期拒绝通过 |
| ISA 编译负例 | x86 baseline 拒绝 PCLMUL；AArch64 baseline 拒绝 DotProd |

核心覆盖十种元素与七种固定宽度、mask 位序、全部尾长、元素对齐但非向量对齐的起点、可复制遍历器、8320 组字节偏移/长度参考、原地 map/zip、长度错误前置拒绝、过滤容量断点和重试、稳定压缩与有序 scatter。浮点覆盖抵消、奇偶长度归约、符号零、NaN/无穷、次正规数、显式融合舍入和转换边界。

保护页检查把输入与输出放在可访问页末，前后相邻页均禁止访问。覆盖 0–129 长度和全部固定宽度；空切片直接指向禁止访问页面时，组合算法与全部失活的掩码访存均不访问该页面。

## 交叉编译与指令检查

| 目标 | 编译 | 指令检查 | 实际执行 |
|---|---|---|---|
| x86_64-linux-musl baseline 核心 | 通过 | 尚未做完整符号审计 | not_run |
| x86_64-linux-musl x86_64_v3 核心 | 通过 | 尚未做完整符号审计 | not_run |
| x86_64-linux-musl baseline+pclmul | 核心/直接指令测试通过 | 四种 lane 组合的 PCLMULQDQ 均存在 | not_run |
| wasm32-wasi-musl simd128 核心 | 通过 | 尚未做完整符号审计 | not_run |
| AArch64 macOS native | 通过 | UDOT/SDOT 均存在 | passed |

使用 Command Line Tools 的 `llvm-objdump --disassemble --no-show-raw-insn` 检查产物，观察到：

```text
udot.4s v1, v2, v3
sdot.4s v0, v2, v3
pclmulqdq $0x0,  %xmm2, %xmm0
pclmulqdq $0x10, %xmm1, %xmm0
pclmulqdq $0x1,  %xmm1, %xmm0
pclmulqdq $0x11, %xmm1, %xmm0
```

上述检查确认直接接口生成所声明的指令，不构成完整 ISA 需求闭包或基线隔离审计。相应自动审计器仍待实现。

## 复现命令

```sh
zig build test-core test-intrinsics test-memory test-package intrinsics-artifact -Doptimize=ReleaseFast -j1 --summary all
zig build test-core-negative test-intrinsics-negative -Doptimize=ReleaseFast -j1 --summary all
zig build test-core-compile -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast -j1 --summary all
zig build test-core-compile -Dtarget=x86_64-linux-musl -Dcpu=x86_64_v3 -Doptimize=ReleaseFast -j1 --summary all
zig build test-intrinsics-compile -Dtarget=x86_64-linux-musl -Dcpu=baseline+pclmul -Doptimize=ReleaseFast -j1 --summary all
zig build test-wasm-compile -Doptimize=ReleaseFast -j1 --summary all
```

尚无新核心与 Highway/Fearless SIMD 的同契约性能对照。此次结果证明功能与当前平台的直接指令行为，不宣称吞吐提升。
