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

[作者源码/原始 81,600 行 CSV/汇编、独立复核报告与父侧复算脚本归档](archives.md) (`qword_mask_carrier_screen.tar.gz`)。

## 后续推进：标量 `XOR 15` 谓词反转与消除冗余 `AND 15`（真实 A/A 816 单元）

在 `47a113e` 基础上，本轮对 `src/mask.zig::QwordAvx2` 做了两处精确微优化（同样保持默认 `Mask` 与旧 opt-in 逐字节不变）：

1. `bitsOf` 直接返回硬件 `vmovmskpd` 结果（x86 架构保证 bits 4..31 零扩展），删除冗余标量 `AND 15`。
2. 整数谓词 `ne`（以及有符号 `i64` `le`/`ge`）改为先执行原生 `vpcmpeqq`/`vpcmpgtq` + `vmovmskpd`，再在标量寄存器上执行 `xor $0xf`（`eq(a,b).invert()` 等），消除循环内向量 `vpcmpeqd`+`vpxor` 全一掩码常量与向量反转依赖链；`f64` 保持原生 `vcmppd` 以严格维持 IEEE NaN 语义。

指令审计确认 `cand.o` 四个入口从 148 条降至 **144 条指令**，依然仅需 `AVX/AVX2/POPCNT/NOPL + base`（剔除 AVX2 后被严格拒绝），且本轮采用**真实 A/A 对照**（`oldA` 与 `oldB` 均为 `47a113e` 独立编译对象，`cand` 为新实现，`hwyClang`/`hwyGcc` 为同 ELF 真实 Highway `cf2ce3b1`）。

81,600 行 / 816 单元结果（全部原始数据、A/A 偏移与负例完整保留；先尝试过的内存 `vandps` 与非查表 store 变体因在 CPU 4/24 上分别退化至 `0.875×` / `0.909×` 而被拒绝）：

| 汇总范围 | A/A (`oldA/oldB`) | `min(oldA,oldB) / cand` | 最快实测 Highway / `cand` |
|---|---:|---:|---:|
| 全部 816 单元（几何平均） | 1.008757×（25 单元超 ±3%） | **1.026618×**（485 <1，10 慢 >3%） | **1.428883×**（171 <1，61 慢 >3%） |
| CPU 4 `predicate_register/128` | 1.0005× | **1.0728×** | **1.1976×** |
| CPU 4 `predicate_register/4096` | 1.0007× | **1.0477×** | **0.9952×**（原 0.9406×，拉近至 0.5% 内） |
| CPU 4 `predicate_store/128` | 1.0030× | **1.0501×** | **0.8209×**（原 0.7800×，仍落后） |
| CPU 4 `predicate_store/4096` | 0.9999× | **1.0421×** | **1.0152×**（原 0.9622×，翻正） |
| CPU 24 `predicate_register/128` | 0.9999× | **1.1203×** | **1.5123×**（原相对旧 Zev 0.9046× 退化已消除） |
| CPU 24 `predicate_register/4096` | 1.0005× | **1.1183×** | **1.5052×** |
| CPU 24 `predicate_store/128` | 1.0000× | **1.0811×** | **1.6829×** |
| CPU 24 `predicate_store/4096` | 0.9992× | **1.1621×** | **1.3204×** |

剩余未闭合差距与负例：CPU 4 `predicate_store/128` 仍为 **0.8209×**（最差混合模式 `pattern=16` 为 **0.5769×**），`bits_store/128` 在 CPU 4 为 **0.9590×**；`cpu24-forward` `bits_store/128/pattern=16` 相对 `min(oldA,oldB)` 出现 **0.9171×**（该条件 A/A 已达 `1.0290×` 漂移）。`zig build test -Doptimize=ReleaseSafe`、三档 `experimental qword mask`（6/6、6/6、baseline 5/1 skip）以及 AArch64 / `-fno-llvm` 编译检查全部通过。

[标量 XOR 15 真实 A/A 81,600 行 CSV、ELF/对象 SHA256、汇编与 ISA 审计归档](archives.md) (`qword_mask_xor15_screen.tar.gz`)。

## 后续推进：消除 16 路间接跳转表的 `store_controls` + 按计数分派（真实 A/A 816 单元）

在 `20fa84c` 基础上，针对 `predicate_store/128` 混合模式（`pattern=16`）低至 `0.5769×` 与 `bits_store/128` `0.9590×` 的瓶颈，本轮探索了 10 轮共 36 个候选，并明确记录被淘汰路径：

- **契约核验**：`compressStore` / `compressStoreMask` 严格要求只写 `dst[0..count]`（保护哨兵与无可读/可写后缀保护页，含 `count == 0` 贴 `PROT_NONE`），因此“当 `dst.len >= 4` 直接整向量覆写 32B”违反契约，直接排除。
- **被拒绝候选**：
  - 纯无分支 256-bit `vpmaskmovq`：虽将 CPU 4 `bits_store/128` 推高至 `1.611×`、`predicate_store/128` 推高至 `0.971×`，但导致 CPU 4 单块 `/1` 暴跌 `-51%`–`-52%`、E 核 CPU 24 整体退化 `-17.0%`（`predicate_store/128` `-39%`），被拒绝。
  - 128-bit `vpmaskmovq` 对、无分支标量/栈暂存、`count >= 2` 统一 16B+16B 重叠（退化 `/4096` `-20%`）及 `tzcnt`+栈索引（引发 32B 栈 spill 停顿）均因跨核/跨长度退化被拒绝。
- **保留方案（`src/ops/compact_qword_x86.zig`）**：引入 512B 专用 `store_controls` 表（对 `count == 3` 将高半区编码为 `[b, c]`），在 `bits == 0` 冷早退后统一执行内存折叠 `vpermd (%rdi,%rsi)`，再按 `count == 1`（`vmovq`）、`count == 4`（冷 32B `vmovdqu`）与 `count == 2/3` 共享 16B `vmovdqu` + `count == 3` 单条 `vextracti128 +8` 完成精确写入，彻底消除 16 路间接跳转表。

当前工作区源码编译对象与实测冻结对象 `.text`（619 B）与 `.rodata`（1,024 B）**逐字节一致**；仓库 `isa_audit` 确认 4 入口从 144 条降至 **132 条指令**，仅需 `AVX/AVX2/POPCNT/NOPL + base`（剔除 AVX2 严格拒绝）。

真实 A/A 81,600 行 / 816 单元复算（`oldA/oldB` 均为 `20fa84c` 独立编译，`AA GM = 1.001023×`，仅 7 单元超 ±3%；独立逐行重算与 `summary.json` 一致）：

| 汇总范围 | 基线 `20fa84c` `HW/Old`（p16） | 新 `HW/cand`（p16） | `min(oldA,oldB) / cand` |
|---|---:|---:|---:|
| **全部 816 单元（几何平均）** | 1.4317×（`<0.97`: 64） | **1.4675×**（`<0.97`: **39**） | **1.0253×** |
| CPU 4 全部 408 单元 | 1.2625×（`<0.97`: 62） | **1.3046×**（`<0.97`: **39**） | **1.0334×** |
| CPU 24 全部 408 单元 | 1.6235×（`<0.97`: 2） | **1.6507×**（`<0.97`: **0**） | **1.0172×** |
| CPU 4 `bits_store/1` | 2.0469× | **2.0457×** | 0.9995× |
| CPU 4 `bits_store/128` | 0.9602×（p16 `0.6431×`） | **1.1490×**（p16 **`1.0288×`**） | **1.1967×** |
| CPU 4 `bits_store/4096` | 1.0295×（p16 `0.6581×`） | **1.2169×**（p16 **`1.0489×`**） | **1.1821×** |
| CPU 4 `predicate_store/1` | 2.0426× | **2.0423×** | 1.0000× |
| CPU 4 `predicate_store/128` | 0.8202×（p16 `0.5840×`） | **0.8343×**（p16 **`0.8941×`**） | **1.0168×** |
| CPU 4 `predicate_store/4096` | 1.0142×（p16 `0.7166×`） | **1.0647×**（p16 **`1.0418×`**） | **1.0500×** |
| CPU 24 `bits_store/128` | 2.3401×（p16 `1.8358×`） | **2.5463×**（p16 **`2.2312×`**） | **1.0882×** |
| CPU 24 `bits_store/4096` | 1.9568×（p16 `1.3092×`） | **2.1758×**（p16 **`1.6227×`**） | **1.1129×** |
| CPU 24 `predicate_store/128` | 1.6859×（p16 `1.2316×`） | **1.6824×**（p16 **`1.5848×`**） | 0.9988× |
| CPU 24 `predicate_store/4096` | 1.3198×（p16 `0.8002×`） | **1.3658×**（p16 **`1.0334×`**） | **1.0345×** |

保留的负条件与权衡：
- 寄存器路径 408 单元基本持平（`minOld/cand` `0.9943–0.9999×`）。
- 49/816 单元相对 `20fa84c` 慢超 3%，主要集中在**单值均匀掩码**（因统一先 `vpermd`）：如 `pat=2`（`CPU 24 predicate_store/128` `old/c = 0.7679×`，但仍快于 Highway **2.054×**）和全满 `pat=15`（`CPU 4 predicate_store/128` `old/c = 0.7928×`、`HW/c = 0.7650×`；`CPU 24` 仍快于 Highway **1.309–1.882×**）。
- CPU 4 `predicate_store/128` 的均匀 `count == 2/3` 模式（最差 `pat=11` `HW/c = 0.7205×`）仍受无 `vpmaskmovq` 约束下的计数分支与两次存储开销限制，故继续保持显式实验 opt-in 边界。
- 全部单测与保护页测试（`experimental qword mask` 6/6、`qword candidate` 4/4、baseline 5/1 skip、AArch64 & `-fno-llvm` 编译检查、`zig build test -Doptimize=ReleaseSafe`）全部通过。

[count-based store 真实 A/A 81,600 行 CSV、ELF/对象 SHA256、汇编与 ISA 审计归档](archives.md) (`qword_store_count_dispatch_screen.tar.gz`)。
