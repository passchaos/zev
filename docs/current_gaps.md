# 完整设计的当前差距

本页按 [design.md](design.md) 的要求核对代码与证据，RVV/线程执行审查基准为 `16e2e36`（2026-12-22），后续其他 OS 构建与公开报告修正单独记录。[implementation.md](implementation.md) 保留逐项清单与历史批次；本页集中描述当前仍需完成的工作。编译、目标执行、最终 ISA 与硬件性能分别判断。

普通 Zig 内核、Block/mask/尾部、标准标量与切片 ABI、多版本对象、具名 Plan、长度策略、真实探测、explain、对象身份、外部归档消费和优化撤销均已有实现及验证。当前不能把整个设计标记为完成。

`0648229` 的 [CI](https://github.com/passchaos/zev/actions/runs/50984328565) 两个 RVV guest 任务已成功：真正的生成 thread Plan 在 VLEN 128/256/512 与无 V 下共验证 131,328 输入，包含保护页、OFF/ON 后重新解析和实际 build_id，见 [ci.json](evidence/rvv_runtime/ci.json)。本项目标执行缺口已经关闭；整个 native 矩阵仍未完成，QEMU 不证明硬件吞吐。

## 需要收口的验收

| 范围 | 已完成 | 当前差距与完成条件 |
|---|---|---|
| 线程与执行范围 | ThreadHost seal、非复用 TLS 身份、线程零入口、在线集合与 fork 冷绑定已验证；1c11ff8 完整 fork 报告通过，e958d80 的两个 Linux native 与 RISC-V ReleaseFast guest 的真实 probe I/O 迁移通过，见 [thread_migration.md](evidence/thread_migration.md) | ARM Linux 的迁移执行和 RISC-V ReleaseSafe 报告尚未取得；亲和性/解析后拓扑及异构范围仍需验证。调用方改变许可、依赖的 VL 或执行域后须重新解析；库不自动修改亲和性或向量状态。 |
| 同版本平台矩阵 | 历史 Linux/macOS/Windows native、Wasm、ARM/SVE/RVV 专项各有执行证据 | 新线程矩阵和当前完整 native CI 尚未归档为全部成功。此前 macOS ReleaseFast 线程任务因未取得 Runner 取消，不算执行。需要对指定发布配置逐项关联源码、对象/最终产物、执行及 ISA。 |
| 指令和链接配置 | x86/ARM、裁剪、ELF LTO 和 RISC-V guest 最终 ISA 已验证；后续解除其他 OS direct 构建被线程测试阻断，FreeBSD 内核 18/18 编译/链接通过 | RISC-V 裁剪/LTO及特殊控制流仍需负例；严格 x86 Debug 和 FreeBSD 默认 ReleaseSafe 消费程序的 TZCNT/BMI 审计已拒绝，Mach-O LTO 被 Zig 0.16 拒绝。未认证配置单列，见 [direct_other_os.md](evidence/direct_other_os.md)。 |
| 发布门禁 | CI 分别执行核心、线程、SVE/RVV、真实负载与 ISA；release-gate 已纳入当前目标的线程行为、Host 负例、fork 与最终线程 ISA，保留核心/包/Wasm/count 检查 | SVE/RVV 外部执行结果仍需聚合；bench-gate 只复算冻结 count 决定。需要定义各平台发布所需证据，并拒绝漏项、旧提交或未运行报告；本批针对性检查不计为完整 release-gate 已通过。 |
| 真实负载与性能 | count/lexical 有真实 Highway/Fearless 对照；CRC 有真实 Highway 对照；真实 FSE/Huffman 保留单版本负证据 | 冻结 Vort CRC、Hetu lexical 和更多部署分布的完整 Plan 复验仍为 not_run；实际消费工程集成与收益还未证明。补齐同契约对照、独立复验、冷启动/体积/构建预算及关键负载退化检查。ARM Linux/SVE/RVV 的 QEMU 不提供硬件吞吐证据。 |

性能验收不要求每个候选胜出。冻结 count 的候选相对最佳合法对照加速比为 0.880，95% 区间 0.877–0.892，关键长度还出现超过 3% 的重复退化，因此保留基线是正确的准入决定。其他入口需要同样完成复验；普通 lexical native/Plan 在部分形状落后于 Fearless，不能将固定宽度局部收益解释为整体领先。

## 原语成本与后续平台扩展

参考 Fearless 的原语扩充已包括精确查表、高位乘法、无溢出平均值、取偶数舍入、饱和浮点转换、PSHUFB/TBL、packed 整数，以及 PMULL/PCLMUL/CRC、DotProd 和实际 lane 的 SVE/RVV 切片内核，见 [intrinsics.md](intrinsics.md)。仍有实际成本差距：32/64-byte 全宽查表、compress/expand、gather/scatter 当前包含逐 lane 实现，某些 64-bit 高位乘法也可能逐 lane 展开。专用替换须保持精确语义，并提供真实调用方、逐档差分、ISA 与收益证据；函数存在不等于硬件加速。

本批新增精确交错布局、向量网络及 NEON 128/64-bit 结构访存；RGBA 示例通过真实库比较选择四向量预加载与字节排列，见 [interleaved.md](evidence/interleaved.md)。通用尾部、宽逻辑向量及 3/8 通道仍需更多真实负载成本证据，RGB/立体声吞吐和完整工程集成待测。Linux 的新增交错步骤已通过；起初 Wasm Debug 超出校验器的局部变量限制，修正后两种模块各 33 项本机实际执行通过，远端需按同版本复核。

Linux x86 拓扑探测失败后仅保留编译基线。`abaf781` 的两个 Linux x86 原生任务已通过绑核切换、线程重新解析以及在线集合变化注入。异构机器和实际热插拔证据仍待补齐，见 [thread_affinity.md](evidence/thread_affinity.md)。

SVE2、Windows runtime/PE 最终 ISA、其他 OS 的 RVV 和依赖固定 VL 的专用计划属于继续扩展的能力。设计 §5.2 明确首版保留固定宽度、其他目标先用 direct；这些能力不能被列为首版缺失功能，也不能提前标为已支持。自动热插拔/亲和性监控不属于当前 API 的保证。

## 推进顺序

1. 补执行范围变化、迁移 I/O 与旧计划的针对性负例。
2. 完成同版本线程/native 发布矩阵，补齐指定 RISC-V 发布配置的链接/ISA 证据。
3. 让发布门禁聚合所需证据，更新平台状态，明确工具链拒绝的配置。
4. 验证真实消费场景并完成冻结 CRC/lexical 等负载复验；根据成本和调用方证据逐个替换原语后端，再决定性能 case 的顺序和 prefer_from。

保持原版 Zig 0.16.0；默认 planned 不因未经校准的额外档位而改变。
