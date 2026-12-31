# 四 lane qword 压缩：新显式候选，非默认准入

基线 `357c60c`。本轮新增 `Block(u64/i64/f64, .{ .fixed = 4 })` 的
`compressAvx2` / `compressStoreAvx2`，仅对 LLVM x86-64 AVX2 + POPCNT 编译目标开放。
默认 `compress` / `compressStore`、32 位后端和其他目标保持不变。它不是旧 C0 的改名交付，
也没有沿用 C0 的正确性或性能成功为新代码背书。

## 实现与契约

512-byte 全宽 signed dword 控制表驱动 VPERMD，寄存器结果的未选中后缀通过整数位操作清零。
store 的空、单命中、全命中绕过表与重排；其余写入精确 16 或 16+8 字节。全部写入只要求
元素对齐，不需要 padding，不触及未写入容量；空 mask 不解引用目标指针。f64 不经过数值转换，
负零及 NaN 的符号/payload 位模式保留。编译期调用在受支持的编译目标上使用可移植语义。

```zig
const D = zev.Block(u64, .{ .fixed = 4 });
const values: D.V = .{ 10, 20, 30, 40 };
var out: [2]u64 = undefined;
const n = D.compressStoreAvx2(&out, D.Mask.fromBits(0b0101), values);
// n == 2; out == { 10, 30 }.
```

这是需要消费方根据自己的分布显式选用的 experimental 接口，不是无条件性能提升。

## 新候选筛选

重新编译两个独立旧 Zev 对照、新显式入口和真实 Highway 的 Clang 21/GCC 13 对照。
同一 x86-64-v3 ELF，两个链接布局，CPU 4/24，bits/predicate × store/register ×
1/128/4096 个块 × 17 种模式；每进程 20 个平衡轮，四进程共 **81,600 原始行、816 条单元**。
旧 C0 的 native 驱动、输入、独立 oracle 和计时协议复用，内核和 Highway 对象重新编译。

父侧独立读取全部整数纳秒，检查每轮五个 slot、相同迭代数、写入数、返回值和输入/输出校验和，
复算全部配对中位数，与原报告逐项一致：

- 全部 816 条单元相对较快旧 Zev 均大于 1，最小 **1.10765×**；等权描述性几何平均 **2.35392×**。
- 相对每轮较快 Highway 的描述性几何平均 **1.24961×**，但仍有 **293/816** 条单元小于 1。
- CPU 4 的单块 `bits_store/pattern1` 相对 Highway 为 **2.2506–2.2507×**，旧 C0 的短 store 退化已消除。
- CPU 4 的长寄存器路径仍是明确短板：最差条件只有 Highway 的 **0.53185×**；
  `predicate_register` 的几何平均 **0.8538–0.8543×**。

这些是单进程/CPU/布局的原始筛选，不是工作负载加权成绩或多进程 95% 准入区间。
CPU 24 的部分 A/A 条件超出 3% 带宽；测量开始时共享主机仍有无关编译。
没有后验归一化、删除负条件或宣称 clean-host。因而只保留显式 opt-in，不能认定全面超越 Highway。

## 两个后续寄存器方案均拒绝

另冻结 A（native predicate 提取 + 原表后清零）和 B（输入先清零 + inactive lane 后缀重排），
不改变 store。完整寄存器矩阵四进程 **40,800 行、408 条单元**，保留原 opt-in 与两个真实 Highway。
此轮 CSV 的 `oldA/oldB/candidate` 分别是原 opt-in/A/B，**不是 A/A 对照**。

父侧独立复算：原 opt-in / A 的几何平均 **0.80738×**，340/408 条负条件；
原 opt-in / B 为 **0.85322×**，311/408 条负条件。两者均未进入生产源码。
codegen 表明 helper 前 packed mask 已产生 mask-byte 栈写；重新构造 canonical qword mask
再提取不能消除这一成本，反而增加指令。没有凭此猜测具体 LLVM pass，通用 Mask 改写仍待独立任务。

## 验证与审计

父侧重新执行 LLVM x86-64-v3 ReleaseSafe/ReleaseFast 的四项测试，各 **4/4** 通过，覆盖全部
16 个 mask、三种元素位模式、精确/额外容量、编译期及 Linux PROT_NONE 页边。
专项 baseline 运行 3 pass/1 guard skip；AArch64 generic 与 x86 自托管仅编译通过。
父侧另验证 baseline、错误元素 u32、错误宽度 f64×8 的三个显式调用均按预期编译拒绝。

使用 Zev 现有逐编码 ISA 审计器，父侧按原版 Zig 实际解析的 v3 特性集合审计独立对象：
ReleaseFast 的 3 个函数/117 条指令，以及 ReleaseSafe 包含支撑函数的 425 个函数/78,996 条指令均通过。
这是这些对象的 ISA 验证，不冒充整个消费程序或全部部署平台审计。

[源码快照、完整正负原始记录、两个被拒绝方案、native 驱动与对象审计](archives.md) (`qword_compact_optin_screen.tar.gz`)。
归档保留原构建路径/命令及可移植复跑说明；不包含原进程 argv 快照，以免泄漏无关进程凭据。
有符号/浮点谓词吞吐、真实列、冷缓存、整段位图和 Parquet 尚未测量；本页不是这些场景的领先证明。
