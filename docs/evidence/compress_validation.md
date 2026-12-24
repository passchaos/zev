# 块压缩：只读剩余容量契约

`Block.compressStore` 只写选中元素组成的连续前缀，剩余容量不应被写入。普通哨兵比较不能发现“读出后再写回相同值”，因此新增独立的 [只读后缀 fixture](../../tests/compact/readonly_suffix.zig)，由公共 [memory 测试入口](../../tests/guard_pages.zig) 导入。

本项只增强测试，**不修改生产实现、不采用待验证的 qword 后端，也不表示性能提升**。

## 覆盖

- `u32/i32/f32` 的全部 256 个掩码与 `u64/i64/f64` 的全部 16 个掩码；两组位模式覆盖负零、正负 NaN、sNaN、无穷和普通值。
- 公开 `Mask.fromBits` 与加载独立 predicate 数据后 `D.ne` 的真实向量谓词入口；fromBits 的所有无效高位置一。它不是穷举全部高位组合。
- 每种输入分别测试 `count`、`count+1`、`N+3` 容量。页面布局为 `PROT_NONE | RW | RO | PROT_NONE`，写入前缀恰好结束于 RW/RO 边界；空掩码包括指向 RO 页的零容量和非零容量目标。
- 源和 predicate 刻意只按元素对齐、不是 32 字节对齐。不同 count 覆盖目标的元素级对齐余数，不声称覆盖三者对齐的完整笛卡尔积。
- oracle 独立逐 lane 选择，以整数位模式检查顺序、写入数和结果；检查整个目标前方与后缀、源和 predicate 不变。

每配置公共调用数为 **9,792**：

```text
3 types × 2 banks × 256 masks × 2 entries × 3 capacities
+ 3 types × 2 banks × 16 masks × 2 entries × 3 capacities
= 9,792
```

RO 后缀允许读取，故本项只证明未发生额外写入，不证明没有额外读取。源、predicate 和目标前方仍用值比较，不能发现写后恢复；本次保护目标是输出后缀。已有精确边界和不可访问页面测试继续保留。

## 实际验证

在冻结的 `bdb96b8d412d5ed11220ffb816a44cf4c19b5e9c` 完整生产源码上，仅覆盖两个测试文件。没有从工作树复制未提交的 Window/reduce。Linux x86-64、Zig 0.16.0、LLVM：

| CPU target | 优化级别 | 公共 guard root | 公共调用 |
|---|---|---:|---:|
| x86_64_v3-fma-bmi-bmi2 | ReleaseSafe | 2/2 | 9,792 |
| x86_64_v3-fma-bmi-bmi2 | ReleaseFast | 2/2 | 9,792 |
| baseline | ReleaseSafe | 2/2 | 9,792 |
| baseline | ReleaseFast | 2/2 | 9,792 |

2/2 包含公共入口的匿名 import 测试与实际 fixture，不是两个重复矩阵。只执行本项过滤测试，不运行全库套件；macOS 仅保持现有 POSIX 条件编译结构，**没有 macOS 执行结果**。例如：

```sh
zig test -fllvm -O ReleaseSafe -target x86_64-linux-gnu \
  -mcpu=x86_64_v3-fma-bmi-bmi2 -lc --dep zev \
  -Mroot=tests/guard_pages.zig -O ReleaseSafe -target x86_64-linux-gnu \
  -mcpu=x86_64_v3-fma-bmi-bmi2 -Mzev=src/root.zig \
  --test-filter 'compressStore never writes'
```

该测试由 `test-memory` 包含；`test-bitmap-memory` 的 `BitmapInto` 过滤**不运行**它。

## 同值写入变异

[可复跑变异工具](compress_validation/suffix_mutation_check.py) 只修改临时源码副本，在公开 `compressStore` 分派前人为插入 `*volatile T` 同值后缀写入；分别限定 dword/qword 和零/非零输出。必须先编译成功，再由已执行测试中的保护故障拒绝；编译错误不能算拒绝。

```text
unmodified: PASS (9,792 public calls)
dword-zero-output-store: REJECTED by protection fault (exit -6)
dword-nonzero-suffix-store: REJECTED by protection fault (exit -6)
qword-zero-output-store: REJECTED by protection fault (exit -6)
qword-nonzero-suffix-store: REJECTED by protection fault (exit -6)
4/4 same-value writes rejected after successful compilation; checkout unchanged
```

上述四个 mutant 的编译均 exit=0；执行时 Zig 报 `Segmentation fault` 后 SIGABRT，exit=-6。独立 control 为 1/1 fixture。没有依靠被优化掉的普通冗余 store。

```sh
python3 -B docs/evidence/compress_validation/suffix_mutation_check.py \
  --repo . --temp-dir /tmp/opencode --log-dir /path/to/new-logs
```

## 原始材料与失败记录

[readonly-suffix.tar.gz](compress_validation/readonly-suffix.tar.gz)：**150,962 B，186 个文件**，SHA256：

```text
e1fe66c736ac261e02b0e3b6a9f117b9f62a0f4b8822c5adc000da6d04a2aae6
```

包内保留完整冻结生产源码、测试覆盖文件、全部成功/失败命令和原始日志、变异源码及脚本。新解包 **185/185** SHA 通过，清单精确覆盖其余文件。没有打包缓存或可执行文件，不把源码/日志归档冒充实际对象审计。

最初 fixture 两次编译失败也保留：首次无类型的 `maxInt(u64) << n` 被提升为超出 u64 的编译期整数，改为对有类型的低位 mask 取反；其次 `std.meta.tags` 未使 noinline 函数的 comptime 参数成为编译期已知，改为显式 enum tuple。之后四配置通过；生产源码始终未改。失败源码由最终文件反向重建，其字节 SHA 与当时记录精确一致，包内明确标为重建，不声称原文件从未改过。

独立只读源码复审未发现阻塞问题，指出的读取、对齐组合和其他区域同值写入边界已在上文披露。此处 qword 运行的是生产基线，不代表临时优化后端已通过本项门禁。
