# u8 wrapping：持续向量 SAD 累加

**采用此候选，同时明确接受 tiny/short 的回退。** 长组相对旧版提升 **7.88–11.34×**，与六种真实 Highway 中最快者的比值为 **0.980–1.081×**：基本追平、部分领先，不是全面胜出。第一版[逐块水平归约候选](wrapping_bytes.md)仍维持拒绝结论。

## 改动边界与算术

性能基线为 `7ac443909b29c736f4b9c3b75bcb0a62c9e6a3b2`；后续 `6ddfa40` 仅增加第一版拒绝记录，未改变生产实现。候选新增36行私有 `src/reduce/wrapping_bytes_x86.zig`，以及 `src/reduce.zig` 的5行分派，无新增公共 API。

仅 runtime、wrapping、u8→u32/u64、x86-64、LLVM、AVX2、长度至少32时进入 outline helper。这是编译目标特性判断，不是新增运行时 CPU 探测。其他后端/架构、comptime、signed、checked/saturating 和 u16 保持原路。

使用项目已有的 `llvm.x86.avx2.psad.bw` 私有 intrinsic 约定；intrinsic 无内存操作数，`Block.load` 负责每次精确32字节读取。四组u64向量累加器持续保存每8字节的 SAD 部分和，整块循环结束后才水平归约，再精确处理标量尾部。全部加法模2^64；最终截断至u32合法，因为模2^64再模2^32等于直接模2^32。剩余长度检查保证不越界，不要求额外对齐或padding。

实际 bridge `.o` 每个 Acc helper为531字节；新u32/u64 wrapper为176/177字节，旧为160/161字节。LLVM展开四条累加链的两组处理，不是八个独立累加器。循环为 `VPSADBW + VPADDQ`，水平归约及向通用寄存器搬运在整块循环之后。正式桥仅保留四个被计时的u8导出，与初筛含u16对照导出的桥分别冻结；两套对象均实际检查，未将初筛机器码直接当作正式机器码证明。

## 正确性与落库范围

- 复用23项配置相关执行：strict-v3 Safe原fixture5 + u8 fixture3；baseline Safe LLVM5；baseline Debug默认后端5；AArch64 Safe QEMU5。
- 新增93项执行：strict-v3 Safe core75；strict-v3 Fast原fixture5 + u8 fixture3；strict-v3 Debug显式 `-fno-llvm`5；大端PPC64 Safe QEMU5。
- 合计 **116项配置相关执行通过**，不是116个不同测试定义。v4/WASI SIMD128仅编译通过，不计入执行数。
- 双API、逐lane/元素偏移、精确保护页尾部、comptime和排除路径均有覆盖。16,843,010字节验证首次u32总和wrap；约67MB用例是长输入回归，不是u64向量lane溢出覆盖。未声称执行了不可行大小的u64溢出输入。
- 97个生产源码文件及两个fixture的验证前后哈希一致。独立审查确认算术、读取范围、架构/后端guard和实际循环结构，无正确性阻塞。
- 落库后复验：Safe **31/31步骤、8/8测试**（含12个既有编译拒绝用例），Fast **6/6步骤、8/8测试**。这16项额外执行单列，不伪装成冻结候选门禁的新增测试定义。fmt/diff检查通过，生产文件和fixture与冻结候选逐字节一致；他人的两个修改哈希未变。
- `tests/wrapping_bytes.zig` 保留独立3测试fixture；`src/build/core_tests.zig` 共用两种wrapping fixture注册逻辑，保留旧专项入口，并新增 `test-wrapping-bytes` / `test-wrapping-bytes-compile`。不复制一份测试构建样板，也不改他人的位图/保护页工作。

## 正式协议

真实Highway固定 `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，包含 `PromoteTo` 1/2/4路与 `SumsOf8` 1/2/4路，全部保留。Clang21/GCC13，Zig ReleaseFast / `x86_64_v3-fma-bmi-bmi2`；C++同ISA、无LTO。同ELF、宽返回u32/u64 ABI，每个类型组合共享同一个noinline间接计时循环。

两编译器 × 两个实际地址顺序相反的布局 × P核CPU4/E核CPU24 × 每条件3进程 = **24进程**。每进程36轮九slot正反轮转，2类型 × 5模式 × 60长度，共 **518,400行**。四个ELF均先通过实际静态审计和 **172,836次比较**；40MiB地址空间限制仅施加于 `--check-only`，不影响timer。所有计时串行绑核，记录受限线程字段；CPU4的SMT同胞5也在选核时检查。不采用全机编译退出门禁，不干预其他任务；快照不是瞬时空闲、核预留或共享资源隔离证明。

每轮取 `min(old,A/A)/new`，先算进程中位数，再算条件跨进程中位数。行业对手逐轮取六种实现最快者再聚合，不是两个family median取min，也不是可部署动态选择器。下表为两布局、全部模式及组内长度的几何均值。全部4,800条件与14,400逐进程条件、固定实现和family字段均保留；不报告未计算的置信区间。

| 类型 / C++ | 中段95…257，旧/新 P / E | 长段1,023…131,073，旧/新 P / E | 长段最快Highway/新 P / E |
|---|---:|---:|---:|
| u32 / Clang | 3.706 / 3.295× | 11.344 / 7.896× | 0.981 / 1.018× |
| u32 / GCC | 3.482 / 3.221× | 11.156 / 7.880× | 1.068 / 1.027× |
| u64 / Clang | 3.805 / 3.198× | 11.235 / 7.918× | 0.980 / 1.021× |
| u64 / GCC | 3.655 / 3.398× | 11.288 / 7.899× | 1.081 / 1.030× |

32…65项 native组旧/新约1.57–1.68×；中段对最快Highway约0.781–1.027×，仍不能声称超过业界最佳。长组对旧版的收益很大，但相对最快Highway的余量很小，甚至部分组略落后。

## 保留的回退与采用取舍

以下未另标注的ns取“新槽跨进程中位数 − min(旧槽跨进程中位数, A/A槽跨进程中位数)”，各槽先算逐轮中位数；单进程省去外层中位数。它与“逐轮先算 `new − min(old,A/A)`，再取进程/跨进程中位数”不是同一估计量。归档单独保留后一种配对差值的全部条件，避免混写。

- tiny 0…3组旧/新约 **0.793–0.955×**；short 4…31组约 **0.917–0.961×**。新分派与布局改变了未进入helper的短路径，不将“仍走原算法”当作性能不变证明。
- u32/Clang/primary/P、6项random聚合 **0.572×/+1.554ns**；全部u32聚合最大增加 **1.691ns**（23项zero）。u64聚合最大增加 **1.710ns**（GCC/primary/E、12项max）。
- 单个保留进程：u32/GCC/reversed/E/p1、18项random **0.347×/+7.839ns**；u64/Clang/reversed/E/p0、27项fullrandom **0.421×/+7.416ns**。它们不是被剔除的异常值；跨进程中位数不能抹去这些代价。
- native聚合仍有小幅回退：u32约 **+0.230ns**，u64约 **+0.209ns**。不能只报告native组均值。
- **逐轮配对差值**口径下，聚合最大回退为u32 **+1.711ns**（Clang/primary/P、6项random），u64 **+1.511ns**（GCC/reversed/E、12项fullrandom）；单进程最大为 **+7.839ns / +7.411ns**。这组值与上述槽中位数之差并列保留，不互相替代。
- A/A条件范围u32约0.9982–1.0032、u64约0.9949–1.0033；接近1不能排除共享慢状态。未用硬件计数器确定慢条件成因，不宣称噪声、缓存或分支预测是已证实原因。

**采用理由是明确的折中**：保持严格语义和平台回退，用小型私有helper取得持续且显著的中长输入提升，并消除第一版相对SAD对手的结构性差距；接受而非隐藏上述短输入损失。不据此调整tiny截止值、删除慢条件或宣布所有场景达到最佳。

## 初筛及 GCC 工具失败记录

独立8进程、18轮初筛共86,400行：长组旧/新7.91–11.31×，最快Highway/新0.977–1.077×。其中u32/32项E核最慢约0.580×/+3.91ns；正式矩阵此项的120个逐进程条件比值为1.599–2.130×，**未复现不等于否定初筛记录**。初筛与正式结果分别保存，不混成增加重复数的同一矩阵。

正式工具初版通过124项普通/`-O`合成fixture测试，但真实GCC静态审计发现其不识别编译器生成的 `__stack_chk_fail` 栈保护失败分支。GCC被拦在正确性/计时之前；已完成的Clang未重跑。新工具快照只修改 `audit_objects.py`，识别唯一、受条件保护、位于第二次时钟之后的栈保护失败epilogue；任意额外调用、计时间隔内失败、缺失或错误guard仍拒绝。

修正后 **162/162普通 + 162/162 `-O`测试通过**，包括针对性负例。真实GCC的6条受保护timer记录通过，Clang补充审计报告与原报告逐字节一致。新GCC目录重新通过全部build/audit/check-only/timing门禁；原失败目录、纯文本traceback和外层exit1日志完整保留，未伪造为成功快照。C++、编译选项、生产候选及计时循环均未改变。此审计证明保留反汇编的经验性结构与内部一致性，不是任意CFG、完整指令解码或不可信生产者真实性证明。

## 复验与证据

专项复验：

```sh
zig build test-wrapping-bytes test-wrapping-widen test-core-negative \
  -Doptimize=ReleaseSafe -Dcpu=x86_64_v3-fma-bmi-bmi2 -j2
zig build test-wrapping-bytes test-wrapping-widen \
  -Doptimize=ReleaseFast -Dcpu=x86_64_v3-fma-bmi-bmi2 -j2
```

[完整归档](archives.md) (`wrapping_bytes_vector/experiments.tar.gz`)包含两套候选桥/ELF、正确性、24正式进程和8初筛进程、全部正负分析、旧GCC失败及新工具恢复记录。不嵌套历史实验包；Highway按哈希映射去重，完整源身份与省略清单保留。

归档 **33,200,567字节**，SHA256：`cbd4f0e12b36c7b9c45bd4cc9fea87f9e416fc538a5cc409ef79d16b356038da`。全新解包普通/`-O`复算通过：1,545文件精确目录、全部保留身份与省略/去重映射、**32进程/604,800行**、全部分析及两种ns估计量逐字节一致。10个负例均拒绝，包括修改formal/screen raw、额外文件/目录及符号链接，两个Python模式均覆盖。66份受限线程快照及凭据模式扫描通过；两处Highway shell变量URL模板按原字节明确分类为非秘密，不放宽其他匹配。

```sh
# 使用尚不存在的新目录，避免覆盖研究原件。
mkdir /tmp/opencode/zev-bytes-replay
tar -xzf docs/evidence/wrapping_bytes_vector/experiments.tar.gz \
  -C /tmp/opencode/zev-bytes-replay
python3 -B /tmp/opencode/zev-bytes-replay/zev-wrap-u8-vector-evidence/REPLAY.py
```

要求Python3.12及标准库。复算不编译、不重跑正确性执行文件或性能计时，不修改解包原件；原绝对路径仅作身份记录，在临时重建树中用各自冻结checker复验。实际objdump逐字节一致是构建时已记录的证据；便携复算解析实际ELF符号和保留反汇编，不声称重新解码全部机器指令。
