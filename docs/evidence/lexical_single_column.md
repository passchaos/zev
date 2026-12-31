# 普通 lexical 单列专用路径与短调用筛选

基线 `8c3c191`。普通 `bench/workloads/lexical.zig::lexicalMeans` 在 `width == 1` 时路由到
`bench/workloads/lexical_scalar.zig`；其余宽度继续沿用既有 `lexical_ordered.zig`，`fixed8`、
历史 scalar oracle、runtime profiles 与默认选档均保持不变。

## 实现与明确语义

- 当 `width == 1` 时，行跨度恒为 1，没有除法或余数几何检查；验证空输入、容量及全部 token 范围前不写入输出。
- 单 token 继续采用精确 BF16 整数展开（负零归正零、signaling NaN 置 quiet 位，其余位逐位保持）。
- 2–3 token 展开累加与范围检查；4+ token 保持严格顺序的 f64 累加。
- 仅在累加结果为 NaN 时进入 `noinline firstNaN` 冷重放，明确保留首个 NaN 累加器载荷；有限热路径不增加逐项分类。
- 同步试验并拒绝了四组备选：初始未展开标量、仅预计算 token 浮点数、按位分类替代窄化后判定，以及 `noinline` 独立单列栈帧（`noinline` 令 `7×1` 相对基线退化约 6.1%，因而保留 `inline` 入口）。四组原始探针源码与样本均随证据归档。

## 最终多核多进程对照

同一 native ELF（SHA256 `139be23b225e2e457f247077de8ba6da677b586d21bba98dcfd44575a4a7ff26`）在 i9-13900K
的 CPU 6 与 CPU 8 上，使用既有 `bench/comparison/lexical_optimized` 13 路径框架（基线 `8c3c191`、
本候选、旧/新 `fixed8`、以及 Highway `cf2ce3b1` 与 Fearless `a0fac979` 全部九条真实外库路径），
覆盖 7 个形状 × 2 个偏移（0/1）× 3 个独立进程，共 **84 份进程记录、21,840 条样本**，每进程 20 轮旋转、正反相间。
独立调用 `report.py` 复算结果与保存的 `summary.json` 逐字节一致。

下表为各核、偏移、独立进程的配对中位数范围；比值大于 1 表示本候选更快，不是跨进程置信区间或普遍加速声明：

| 列数 × token 数 | 基线 `8c3c191` / 新普通 | 较快 Highway / 新普通 | 较快 Fearless / 新普通 |
|---|---:|---:|---:|
| 1 × 1 | 1.7288–1.7342× | 1.5386–1.5454× | 1.2093–1.2130× |
| 1 × 2 | 1.7972–2.0880× | 1.3032–1.3689× | 1.0631–1.0679× |
| 1 × 3 | 1.9718–2.1378× | 1.4369–1.4810× | 1.3087–1.3739× |
| 1 × 7 | 1.2103–1.3365× | 0.9241–0.9626× | 0.8102–0.9474× |
| 1 × 32 | 1.1361–1.1851× | 1.0648–1.0717× | 1.2153–1.2259× |
| 7 × 1（对照） | 0.9975–1.0002× | 1.0199–1.0408× | 1.1639–1.1690× |
| 768 × 32（对照） | 1.0007–1.0017× | 1.0083–1.0585× | 0.9540–1.0125× |

### 明确保留的负条件与剩余差距

- `1 × 7` 相对基线提速 **1.2103–1.3365×**，但全部 12 份进程记录仍落后于最快实测 Highway（**0.9241–0.9626×**）
  与 Fearless（**0.8102–0.9474×**）。反汇编显示 inline 入口仍保留宽向量函数的大栈帧、callee-saved 保存与 `vzeroupper`，
  在 4–7 token 极短循环下开销占比偏高。
- `7 × 1` 在 12 份记录中有 11 份相对基线为 **0.9975–0.9999×**（约 0.01%–0.25% 差异，新增一个 `width == 1` 判断），
  `768 × 32` 保持 **1.0007–1.0017×**，但偏移 0 上 Fearless 仍略快（**0.9540–0.9610×**）。
- 另在 x86-64 `baseline`（SSE2）CPU 6 偏移 0 做了 6 个形状单进程复核：`1×1` 为 `1.686×`（HW `1.455×` / FS `1.371×`）、
  `1×2` 为 `1.874×`、`1×3` 为 `1.690×`、`1×7` 为 `1.450×`（HW `1.024×` / FS `1.083×`）、`1×32` 为 `1.371×`、`7×1` 为 `1.022×`。

## 正确性、保护页与最终 ISA 验证

- `tests/lexical_ordered.zig` 补齐 14×14/14×14×14 组合（含正负零、次正规数、无穷大、sNaN/qNaN 组合）及 2–3 token 非法索引回滚与保护页测试。
- native LLVM Debug / ReleaseSafe / ReleaseFast：**5/5** 通过。
- x86-64 `baseline` ReleaseFast：**5/5** 通过。
- AArch64 Linux musl ReleaseFast + `qemu-aarch64-static`：**5/5** 通过（仅正确性，不代表 ARM 硬件吞吐）。
- 强外库 `bench/comparison/lexical_optimized/verify.zig` ReleaseSafe：**1/1** 通过。
- 仓库 `zig build test-workloads-compile test-workloads test-lexical`（含最终 ISA 审计）：全部通过。

[完整 84 份进程样本、baseline 复核、全部测试日志与四组被拒绝探针](archives.md) (`lexical_single_column_screen.tar.gz`)。
