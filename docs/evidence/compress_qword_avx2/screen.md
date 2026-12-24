# 四通道 qword C0 初筛：完成，但原样候选不准入

**决定：拒绝将固定 C0 原样作为无条件公共后端采用；不为原样 C0 追加正式准入计时。** 生产算法不变。不能按本轮成绩事后选择长度、mask、API、CPU 或布局子集，声称 C0 获准。

[正确性/codegen](validation.md)、[实际基准门禁](benchmark-build-check.md) 与本轮性能判断相互独立。门禁通过并不保证稳定收益；本轮也没有超越 Highway 或业界最佳的证据。

## 唯一一次固定初筛

授权 SHA256 `edbee3ae3f8fba705e894213e130ea2a4e5143ced4ccdd7bb2274a92aa33d4c4`，绑定唯一新输出路径和既有 source/protocol/build。

```text
CPU4 forward  PID472717: exit 0, VALIDATED, 20400 rows
CPU4 reverse  PID472887: exit 0, VALIDATED, 20400 rows
CPU24 reverse PID473057: exit 0, VALIDATED, 20400 rows
CPU24 forward PID473360: exit 0, VALIDATED, 20400 rows
run.status = PASS_SCREEN_ONLY; retries = 0
raw rows = 81600; summary cells = 816
```

四进程严格串行，无重试、替换 CPU、择优重跑、校准或 overhead 相减。每轮配对计算六种对照/candidate 比值，再取单进程 median。执行与校验成功，不等于候选准入。

初筛前曾因其他工作树的 Lux 验证拒绝启动；后续退出通知 helper 又误将常驻 `miniserve --enable-tar` 匹配为压缩任务。两项准备记录均保留，均发生在调用原生 screen 之前。确认实际进程快照后由原启动器执行上述唯一初筛。计时期间本任务没有启动并行编译、归档或测试；瞬时进程检查不能保证整个共享主机永无新增后台活动。

## 全部结果，而非只报均值

下面是对全部 204 cells **等权描述性几何均值**，不是工作负载分布、置信区间或准入分数。大于 1 表示 candidate 更快；minAA/minHighway 都是在每轮取较快对照，再求配对比值。

| CPU / layout | minAA/candidate GM | minHighway/candidate GM | minAA < 1 cells | minHighway < 1 cells |
|---|---:|---:|---:|---:|
| 4 forward | 2.239329 | 0.952524 | 30/204 | 134/204 |
| 4 reverse | 2.323158 | 0.948697 | 30/204 | 132/204 |
| 24 forward | 1.771399 | 1.175416 | 34/204 | 101/204 |
| 24 reverse | 1.738942 | 1.176116 | 33/204 | 106/204 |

全部 816 cells 中，oldA、oldB、Clang、GCC、minAA、minHighway 的 sub-one cells 分别为 **126、126、462、260、127、473**。六列共 **1,574 条负 ratio/cell 记录**，并非 1,574 个不同条件；完整负 rounds 与全部正负 cells 均保留。

### 拒绝原因与控制边界

以 `r = median(min(oldA_ns,oldB_ns)/candidate_ns)` 定义方向性慢于 3% 为 **r < 100/103**，不是简单 r < 0.97：

- **126/816** layout-specific cells 达到该阈值；P 两布局各 30，E 各 33。
- 同一条件在两布局都达到阈值的有 **63/408 CPU-specific conditions**；126 cells 的全部 20 rounds 均达到该方向性阈值。
- 主要集中于 **单块 store**：P 两 store 入口的 patterns 1–14、16；E 两 store 入口的 patterns 1–16。另有 E `bits_store /4096/pattern15`。
- P `bits_store /1/pattern1` 两布局 r 约 **0.5021 / 0.5019**，隐含 elapsed-time slowdown 约 **99.16% / 99.24%**。这是正常公共短调用，不是可忽略的罕见输入。
- register 的 minAA 比值没有负 cells，且部分较长输入收益很大；但不能以此抵消公共 store 回退。CPU4 的 `predicate_register /4096` 对 minHighway GM 约 **0.580**，也不支持全面领先。

A/A 不处处干净：oldA/oldB cell median 超出 `[100/103,1.03]` 的数量，P forward/reverse 为 **3/0**，E 为 **16/23**；E 单元范围 **0.814472–1.217411**。不得用近 1 的总体 A/A 均值掩盖单元差异，也不得后验归一化。主要退化对两个独立 old control 都存在，最差 P 单元的 A/A 近 1；归档 `REVIEW.md` 保留详细趋势与限制。

**一进程/CPU/layout 不是独立重复试验；20 rounds 和两种布局不构成多进程置信区间。** 以上是足以停止原样候选的筛选判断，不伪称正式 95% CI 门禁已运行并失败。没有真实列计时、冷缓存、浮点谓词、整段 bitmap 或 Parquet 结论。

## 完整归档与可移植复核

- [screen.tar.gz](screen.tar.gz)：**1,149,851 B，57 个 regular files**，包含全量 raw/summary、授权、准备失败、普通/`-O` 分析、冻结分析器、协议与 build manifest。
- [screen-replay.tar.gz](screen-replay.tar.gz)：新解包四条复核命令、argv/exit/stdout/stderr、封存工具和总结收据。

```text
screen archive SHA256: 39f89664af600b816466cb7cec2577b9e975ee03ba000a27aeec08f2d138022c
MANIFEST.json SHA256: 1976b7e6d4582f0d4bd4a947a4d71175c8854a54ffabbd6c99cb60f1b951e7d8
screen-replay SHA256: c502e4c902b7238fcf42304ca77f5c551dc550edf3a5b06f61b27bf361ee3168
original summary SHA256: f55544030517cb423a10fbda257aacf948bf90279f045455d39336e12fd48400
```

父侧新解包后，普通 Python 和 `-O` 的 identity 检查及预先冻结 analyzer 均 exit 0；重算 **81,600 rows、816 cells、4,896 exact paired medians 和全部 1,574 negative records**。两模式 stdout、四个重算输出文件均逐字节一致，且与原初筛分析一致；57 个冻结输入文件未被修改。

```sh
python3 -B /new/qword-screen/verify.py \
  --manifest-sha256 1976b7e6d4582f0d4bd4a947a4d71175c8854a54ffabbd6c99cb60f1b951e7d8
python3 -B /new/qword-screen/analyze_screen.py \
  /new/qword-screen/screen /new/arithmetic-output
```

输出目录必须是包外的新目录；再以 `-O` 使用另一个新目录核对即可。仅需 Python 标准库，不执行原生程序。identity checker 核对文件与历史闭环，analyzer 单独复算算术；不能冒充重新编译、机器码复审或 native replay。

只有三份进程快照中的**无关进程 argv** 为避免泄漏凭据而脱敏，原/发布 SHA 与理由列于 `PROCESS-REDACTIONS.json`，完整原件留在本地。没有删除或脱敏任何计时样本、错误、候选、协议、负 cells 或负 rounds。

下一候选须重新冻结和验证，首先解决一般公共 store 短调用成本与寄存器路径相对 Highway 的差距；不沿用 C0 的得分替新代码背书。
