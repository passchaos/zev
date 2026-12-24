# 构造感知四 lane qword Mask 载体（显式实验 API）

基线 `8c3c191`（在 `467efdd` 上交付）。针对 `qword_compact_optin.md` 中暴露的
`predicate -> movemask -> byte stack write -> canonical reconstruction` 成本，本轮新增独立的、
受描述符身份约束的实验载体 `Block(u64/i64/f64, .{ .fixed = 4 }).MaskAvx2`（工厂 `src/mask.zig::QwordAvx2`）
及 `compressMaskAvx2` / `compressStoreMaskAvx2`。

## 兼容边界与表示取舍

- 默认 `Mask`（`src/mask.zig::Of` 前 75 行）与公开 `.lanes` 直接读写/可变语义逐字节保留；
  x86-64 下旧 `Mask` size/align 仍为 `1/1`，新 `MaskAvx2` 为 `4/4`，两者故意不可隐式互换。
  旧 `compressAvx2` / `compressStoreAvx2` 的 `.text`/`.rodata` 与原基线逐字节一致。
- 隔离冻结并对比了两种表示：canonical `@Vector(4, i64)`（方案 C）与 scalar `u32` 低 4 位载体（方案 S）。
  两者在 `predicate -> register` 路径均消除了 mask-byte 栈写与 canonical 重建（`compare -> native XOR -> 一次 vmovmskpd -> and 15 -> LUT -> vpermd -> vpsrad -> vpand -> store`，0 向量 spill）；
  但方案 C 在 `fromBits` 路径重建向量导致 **399/816** 相对原 opt-in 退化，被拒绝，仅保留方案 S 为显式实验入口。

## 81,600 行 / 816 单元独立双重复算结果

同一 x86-64-v3 ELF（五槽：`oldA` 原 opt-in、`oldB` 方案 C、`candidate` 方案 S、`hwyClang` Clang 21、`hwyGcc` GCC 13；
使用真实 Highway `cf2ce3b1`，**非 A/A 对照**），CPU 4 与 CPU 24 各跑正反两种链接布局，覆盖
`[1, 128, 4096]` × 17 种模式 × `bits/predicate` × `register/store` = 204 条件 × 20 平衡轮，
共 **81,600 条原始行、816 条单元**。独立复核 agent 与父侧分别重算全部整数纳秒、校验和、迭代数与比率，
结果与原表逐项精确一致（描述性等权几何平均，非工作负载加权或 95% 准入区间）：

| 汇总范围 | 原 opt-in / S 几何平均 | 最快实测 Highway / S 几何平均 | S 慢于原 opt-in | S 慢于 Highway |
|---|---:|---:|---:|---:|
| 全部 816 单元 | **1.1090698×** | **1.3868300×** | 205 / 816（>3% 慢 55） | 173 / 816（>3% 慢 117） |
| CPU 4 forward | 1.158224× | 1.233214× | 40 / 204 | 78 / 204 |
| CPU 4 reverse | 1.166658× | 1.236163× | 43 / 204 | 82 / 204 |
| CPU 24 forward | 1.056167× | 1.551298× | 57 / 204 | 6 / 204 |
| CPU 24 reverse | 1.060150× | 1.564168× | 65 / 204 | 7 / 204 |

关键细分（全部保留负例，不挑子集）：

- `bits_register/4096`：CPU 4 `orig/S` **1.907×**、`HW/S` **1.687×**；CPU 24 `orig/S` **1.670×**、`HW/S` **1.610×**，
  原 0.53× 长寄存器短板在该探针中已消除。
- `predicate_register/4096`：CPU 4 `orig/S` **1.570×**，但 `HW/S` 仍为 **0.9406×**（全部 17 模式仍慢约 6.3%）；
  CPU 24 `orig/S` **1.187×**、`HW/S` **1.348×**。
- `predicate_register/128`：CPU 24 双布局 `orig/S` 均退化至 **0.9046×**（全部 17 模式方向性慢 >3%）。
- `predicate_store/128`：CPU 4 `HW/S` 仍为 **0.7800×**。
- 最差单元：`cpu24-forward` `bits_store/1/pattern0`，`orig/S` **0.4288696×**、`HW/S` **0.4181690×**（反布局近 1），完整保留未重跑或剔除。

## 验证、ISA 审计与公开局限

- 独立复核补充了 12×12 标量六谓词/按位 select/压缩参考（2,592 次比较）、保护页 store 逐 word 内容校验与编译期 exact store/ABI 断言。
- `zig test src/block.zig -O ReleaseSafe/ReleaseFast -mcpu=x86_64_v3 --test-filter 'experimental qword mask'` 各 **6/6** 通过；
  旧 `qword candidate` 各 **4/4**；默认 `root.zig --test-filter 'mask '` **13/13**；baseline **5 pass / 1 guard skip**；
  AArch64 generic 与 `-fno-llvm` 编译通过；7 项不支持目标/类型/宽度负例全部按预期编译拒绝。
- 独立 `iced_x86` + 仓库 `isa_audit` 审计确认当前源码编译对象（`.text` 740B / `.rodata` 768B，148 条指令）与测量冻结对象逐字节一致，
  仅需 `AVX/AVX2/POPCNT/NOPL + base`，无 AVX-512。
- **保留的证据局限（不掩盖）**：
  1. 原工作目录 `ARTIFACTS.sha256` 中 `objects/original.o` 校验不匹配（`mtime` 晚于计时，其余 13 项含实际两份计时 ELF 全匹配）；
     现 `original.o` 的 `.text`/`.rodata` 与归档基线相同，但不再声称旧完整对象哈希未变。
  2. 外部对照 `HighwayGcc` 含 4 条向后兼容的 `ENDBR64`（IBT 元数据），候选对象自身无此需求。
  3. 本轮为单进程/单布局、共享主机（启动时有无关进程）、无 A/A 对照，且仅计时 `u64` 谓词；
     下一步待检验假设是在比较构造器中将非活动比较直接 `vmovmskpd` 后标量 `XOR 15`，消除 CPU 4 长谓词中剩余的向量反转与 `AND 15` 依赖链。

[作者源码/原始 81,600 行 CSV/汇编、独立复核报告与父侧复算脚本归档](qword_mask_carrier_screen.tar.gz)。
