# x86-64 `baseline`（纯 SSE2 无 POPCNT）16-lane `Mask.count` 向量化（`psadbw`）

## 1. 瓶颈定位

对 `src/mask.zig` 做三档位 66 核反汇编扫描发现，在无硬件 `POPCNT` 的 `baseline` 档位上，
`Mask.count` 会先 `pmovmskb` 提取标量位图，再把 `@popCount(u16)` 展开成 **19 条标量 GPR SWAR 指令**
（`m_cnt_u8x16` 共 25 条、`m_cnt_u16x16` 共 29 条、`m_cnt_u32x16` 共 35 条）。
Google Highway 的 `hn::CountTrue` 在 `-march=x86-64` 下同样走 `PopCount(BitsFromMask)` 标量 SWAR 路径。

## 2. 改动与负结果筛选

在 `src/mask.zig` 中仅对 **`x86_has_sse2 and !x86_has_popcnt and D.N == 16`** 启用 SSE2 `psadbw` 计数：
将 16-lane 布尔向量映射为 `0 / -1` 字节，`0 -% neg` 得 `0 / 1`，一条 `llvm.x86.sse2.psad.bw(ones, 0)`
完成 16 字节横向求和，最后把两个 64 位和相加。

**保留的负结果（不上线）**：
- `D.N == 8`：向量谓词来源（`D.eq().count()`）赢 `1.78–1.91×`，但标量位图来源（`Mask.fromBits().count()`）
  在 P 核回退到 **`0.819–0.823×`**（解包 8 bit 到 XMM 的代价高于 8-bit SWAR），故**拒绝**。
- `D.N == 32 / 64`：向量谓词来源赢 `1.51–2.33×`，但 `Mask.fromBits().count()` 回退到 **`0.356–0.792×`**，
  故**拒绝**。
- 仅 `D.N == 16` 在向量谓词来源**和** `Mask.fromBits` 来源上均全核严格占优，无任何回退。

## 3. 四核同 ELF 实测对照（`baseline`，P 核 `6, 12` + E 核 `18, 20`，正反双序 × 15 轮中位数）

同一 ELF 链接 `ha` / `hb`（A/A 对照，均来自 `e3b101b`）、`ca`（候选）、`hwy_clang`（pinned Highway
`cf2ce3b1` Clang-21 `-march=x86-64`）、`hwy_gcc`（GCC-13 `-march=x86-64`）。原始 CSV 与
`isa_audit.json` 归档于 [mask_count_baseline_x86.tar.gz](mask_count_baseline_x86.tar.gz)。

- **A/A 质量**：48 组样本 `GM = 1.0001`，范围 `[0.9812, 1.0210]`（最大偏差 2.1%）。
- **逐 case 结果（基线取保守 `min(head_a, head_b)`，外对照取 `min(hwy_clang, hwy_gcc)`）**：

| case | P 核 `HEAD/Cand` | E 核 `HEAD/Cand` | 4 核 GM `HEAD/Cand` | 4 核 GM `bestHW/Cand` |
|---|---:|---:|---:|---:|
| `pred_u8x16` | 2.001× | 1.959× | **1.980×** | **1.993×** |
| `pred_i8x16` | 2.104× | 1.960× | **2.031×** | **2.034×** |
| `pred_u16x16` | 1.975× | 2.037× | **2.006×** | **3.493×** |
| `pred_u32x16` | 1.476× | 1.144× | **1.299×** | **2.616×** |
| `pred_f32x16` | 1.505× | 1.374× | **1.438×** | **2.793×** |
| `bits_u8x16`（`fromBits`） | 1.439× | 1.307× | **1.372×** | — |
| **几何均值** | — | — | **1.657×** | **2.529×** |

## 4. 验证门禁

1. **单测**：`src/core_tests.zig` 在 `baseline`（170+2）、`x86_64_v2`（170+2）、`x86_64_v3`（172/172）与
   `-fno-llvm`（168+4）全部通过；`src/mask_tests.zig` 以 `x86_64-linux-musl -mcpu=baseline` 交叉编译后
   在真实 QEMU `qemu-x86_64-static -cpu qemu64` 下全部通过。
2. **四档位真实 `iced_x86` ISA 审计**：
   - `baseline`：**PASS**（6 函数 / 113 条指令 / 5 条 `psadbw` / 0 `call`）
   - `x86_64_v2`：**PASS**（73 条指令 / 0 `call` / **与 HEAD 反汇编逐字节一致**）
   - `baseline+avx2+popcnt`：**PASS**（63 条指令 / 0 `call` / **与 HEAD 反汇编逐字节一致**）
   - `x86_64_v3`：**PASS**（63 条指令 / 0 `call` / **与 HEAD 反汇编逐字节一致**）
   - 负向自检（用 `baseline` 集合审计 `x86_64_v3` 目标文件）：**按预期拒绝**。
