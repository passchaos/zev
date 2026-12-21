# 内核构建与调用链验证

本批在 Zig 0.16.0、AArch64 macOS 上验证 `addKernels` 的实际消费路径。上一批 SIMD 核心证据见 [core_intrinsics.md](core_intrinsics.md)。

## 已验证

| 范围 | 证据 |
|---|---|
| native / baseline 生成模块 | ReleaseSafe：native 2/3 通过、1 项 runtime 专用测试跳过；baseline 3/3 通过 |
| 纯选择器与探测快照 | Debug/ReleaseSafe 7/7，通过全边界、强选、缺少能力、OS 状态、scope 与快照 seal 检查 |
| ABI 与签名负例 | 13 个非法 ABI、1 个缺少入口、1 个签名不匹配均按预期拒绝 |
| 普通切片 / 标量 / void / 零参数 | countStarts、satAdd、fill、size、empty、显式 noalias copy 的实际调用通过 |
| 专用算法安全下限 | `requires_len=128`、`prefer_from=512`；127/128/129、511/512/513 的普通/available/require 路由与结果通过 |
| 实际入口 | 测试构建在真实 C 入口记录计数，执行前后严格增加一次；发布默认关闭该计数 |
| 外部独立包 | 同时导入 Zev 核心与两组同源内核，native 和 baseline 均成功构建、链接、执行 |
| 同名与共享模块 | 相同注册复用模块；不同 namespace 的同名组共存，基线实现与探测模块共享身份 |
| 对象缓存 | 仅将 `prefer_from=64` 改为 128，计划重新构建，两个额外对象均显示 cached |
| 模式 / 清单负例 | native 强制 runtime、没有候选、重复/未知 profile、缺少/错误 length_arg、同组不同配置均拒绝 |
| x86_64 Linux baseline / v3 | ReleaseSafe 生成模块和独立 v3 对象已交叉编译、链接；not_run |
| AArch64 Linux baseline / I8MM | ReleaseSafe HWCAP/HWCAP2 探测、生成模块与独立对象已交叉编译、链接；not_run |
| wasm32-wasi simd128 | 生成 direct 模块已交叉编译、链接；32-bit usize/isize 签名由目标解释；not_run |

外部包实际输出包括：

```text
external package mode=direct reason=native_target selected=base observed=1
external package mode=runtime reason=runtime_selected selected=arm_i8mm observed=1
external performance-only change reused kernel objects: passed
```

这个输出证明实际调用进入了计划绑定的对象；它不证明该实现更快，也不证明 countStarts 使用了 I8MM 指令。候选对象的允许特性与最终使用的指令须由完整指令审计进一步核对。

## 构建与隔离

签名清单生成 Zig 具名方法、内部 C 包装和强 `@extern` 引用。目标对象分别通过 `addObject` 编译，只导入该目标的内核及依赖图；基线只导入一次。C 包装不增加 `noalias`，用户显式声明的函数契约在目标侧核对。

对象源码使用独立的 WriteFiles 节点，避免计划或性能分界改变对象路径。Debug/ReleaseSafe 对象通过窄 C 边界将失败消息转交基线侧处理。测试观察器只在 `observe_calls=true` 时生成；额外对象引用基线计数函数，不持有可变的观察状态。

x86 v3 的完整模型还包含 `crc32` 与多个性能标记。CRC32 按 CPUID SSE4.2 位核对；`allow_light_256_bit`、false dependency 和 fast operation 标记依据编译器定义归类为调优，所对应的实际 ISA 需求仍保留。未知新增特性继续拒绝发布。

Linux x86 的 CPUID 结果与所有在线 CPU 的 `/proc/cpuinfo` flags 取交集，过程中不修改亲和性。XGETBV 在独立的 noinline 函数中，仅经 XSAVE、OSXSAVE、AVX 守卫调用。AArch64 使用 macOS sysctl 或 Linux auxv HWCAP/HWCAP2；FP16 要求同时确认 scalar 与 SIMD 能力。

## 仍待补齐

完整对象/最终产物指令审计、低报负例、真实 Linux 执行、更多 profile/platform 运行证据、静态库重复嵌入、性能对照与默认策略校准仍待完成。当前 `manifest_id` 关联规范配置；`build_id` 为 null，尚未用最终对象与链接产物的摘要替代。

依赖图验证提供一个同时引用 Zev 的辅助模块，在编译期核对它与内核的完整 CPU 特性集合及向量宽度；native、baseline、Linux AArch64 与 x86 v3 的构建均通过。

缺少对象的外部链接负例已通过：移除生成模块的对象依赖后，链接因缺少强 `zev_abi1_*` 符号失败，未悄悄回退到基线。
