# x86-64 `tableLookup`/`tableLookup2` 与 `saturatingAbs`/`popCount`/`byteSwap` 优化证据

## 1. 背景与根因诊断

对 `936a6e3` 的三档位（`baseline`、`x86_64_v2`、`x86_64_v3`）反汇编扫描暴露了以下性能与指令膨胀问题：
1. **`Block(u8, .{ .fixed = N }).tableLookup` 与 `tableLookup2`（`src/ops/lookup.zig`、`src/ops/lookup_x86.zig`）**：
   - `N == 8`（`u8x8`）在 `lookup.zig` 中缺失 SSSE3/AVX2 快路径，导致即使在 `x86_64_v3`/`x86_64_v2` 下也退化为标量分支 + 栈溢出循环（`lut1_u8x8` **89–97 条指令**，`lut2_u8x8` **189–205 条指令**）。
   - `N == 16`（`u8x16`）使用 `@select(u8, indices < D.splat(16), indices, D.splat(0x80))`（生成 `vpminub + vpcmpeqb + vpbroadcastd + vpblendvb` 4 条指令）且调用了旧式非 VEX `pshufb` 内联函数（在 `x86_64_v3` 中造成 VEX 与非 VEX SSE 指令混用）。
   - `N == 32` 与 `N == 64` 在 `-mcpu=x86_64_v2`（有 SSSE3/SSE4.1，无 AVX2）下因仅门控 `use_avx2` 而回退为标量循环（`lut1_u8x32` **390 条指令**，`lut2_u8x32` **780 条指令**，`lut2_u8x64` **293 条指令**）。
   - AVX2 的 `shuffle32` 采用多级 `vpsllw + vpblendvb`（`vpblendvb` 为 2-uop 端口受限指令），在 Gracemont E 核与 Raptor Cove P 核均存在端口瓶颈。
2. **`Block.saturatingAbs`、`Block.popCount`、`Block.byteSwap`（`src/ops/bits_x86.zig`、`src/ops.zig`）**：
   - `saturatingAbs` 原 `@select(T, value < 0, 0 -| value, value)` 在 `i32`/`i64` 生成 `vpsubd/q + vpcmpgtd/q + vpxor + vbroadcast + 2×vblendvps/d`（10–62 条指令，跨浮点域混合），在 `i16`/`i8` 生成 `vpcmpgtw + vpsubsw + vpblendvb`。
   - `popCount` 在 `u32`/`i32` 上对字节 `popcount` 求和时生成 `vpxor + vpunpckhdq + vpsadbw + vpunpckldq + vpsadbw + vpackuswb`（6 条指令），在 `u16`/`i16` 生成 `vpsllw + vpaddb + vpsrlw`（3 条指令）。
   - `byteSwap` 在 `baseline`（SSE2）下对 `u32`/`u64` 生成 `punpckhbw + pshuflw + pshufhw + punpcklbw + ... + packuswb`（22–26 条指令）。

## 2. 架构与数学恒等式优化

1. **`src/ops/lookup_x86.zig`（127 行）与 `src/ops/lookup.zig`（67 行）**：
   - **`N == 8`（SSSE3/AVX2）**：将 8B 表与 `indices` 零扩展至 16B，利用 `idx16 +| @splat(0x70)` + 单条 `vpshufb`/`pshufb` 完成 `tableLookup(8)`（89–97 → **6 条指令**）；`tableLookup2(8)` 将两张 8B 表直接拼成单个 16B 寄存器，单条 `vpshufb(join(a, b), idx16 +| @splat(0x70))` 一步完成（189–205 → **8 条指令**）。
   - **`N == 16`（SSSE3/AVX2）**：`tableLookup(16)` 直接采用 `avx2_ops.shuffleBytes128(table, indices +| @splat(0x70))`（9–10 → **6 条指令**，彻底消除非 VEX 混用）；`tableLookup2(16)` 利用恒等式 **“`(idx ^ (k * 16)) < 16` 当且仅当 `idx in [16*k, 16*k + 15]`”**，通过 `(idx ^ 0x10) +| 0x70` + `vpshufb` + `vpor` 消除 `vpblendvb`（17–20 → **12–13 条指令**）。
   - **`N == 32, 64`（SSSE3/SSE4.1 与 AVX2）**：在 `x86_64_v2` 新增 128 位分块查表（`lut1_u8x32` `390→22`、`lut2_u8x32` `780→39`）；在 AVX2 `shuffle32` 用 1-uop `(idx ^ (k * 16)) +| 0x70` + `vpshufb` + `vpor` 替代 2-uop `vpsllw + vpblendvb`。
2. **`src/ops/bits_x86.zig`（522 行）**：
   - **`saturatingAbs`**：
     - `i8`：`@bitCast(@min(@as(UV, @bitCast(value)), @as(UV, @bitCast(@as(V, @splat(0)) -| value))))`（`vpsubsb + vpminub`，因为非负值在无符号域为 `0x00..0x7f`、负值在无符号域为 `0x80..0xff` 且 `0 -| (-128) = +127 = 0x7f`）；
     - `i16`：`@max(value, @as(V, @splat(0)) -| value)`（`vpsubsw + vpmaxsw`，SSE2/SSE4.2/AVX2 通用）；
     - `i32`：SSE4.1/AVX2 下 `@intCast(@min(@abs(value), @as(UV, @splat(0x7fff_ffff))))`（`vpabsd + vpminud`，2 条核心指令）；SSE2 下 `u = @abs(value); u -% (u >> 31)`；
     - `i64`：`u = @abs(value); u -% (u >> 63)`（无符号 `u = @abs(value)` 仅在 `value == minInt(i64)` 时第 63 位为 1，减去该位即得 `0x7fffffff_ffffffff`，零 `vblendvpd` 与常量加载）。
   - **`popCount`**：`u16/i16` 通过 `pairwiseWideningAdd(u8, u16, bytes, byte_pops)`（单条 `vpmaddubsw`）水平合并字节计数；`u32/i32` 再接 `pairwiseWideningAdd(i16, i32, ...)`（单条 `vpmaddwd`）。
   - **`byteSwap`（`baseline` SSE2）**：16 位字内高低字节交换 `(w << 8) | (w >> 8)` 后接 `pshuflw/pshufhw`（32 位 `$0xb1`、64 位 `$0x1b`），将 SSE2 指令数从 22–26 压至 17。

## 3. 四核双序同 ELF 实测对照（P 核 `6, 12` + E 核 `18, 20`，22,000 行原始样本）

同一 ELF 链接 `headA`、`headB`（A/A 对照）、`candidate`、`hwyClang`（Clang 21.1.8）与 `hwyGcc`（GCC 13.3.0，Pinned Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`），在四核 `6, 12, 18, 20` 上正反交替运行（12 份原始 CSV / 22,000 行样本独立重算）：

### 3.1 三档位四核分类几何均值汇总

| 档位 | 全 25 核 `HEAD / Cand` | 全 25 核 `bestHW / Cand` | `LUT` (8 核) `HEAD / Cand` (`bestHW / Cand`) | `SAT` (8 核) `HEAD / Cand` (`bestHW / Cand`) | `POP` (6 核) `HEAD / Cand` (`bestHW / Cand`) | 4 核 A/A GM |
|---|---:|---:|---:|---:|---:|---:|
| **`x86_64_v3`** | **1.9866×** | **1.3009×** | **3.2488×** (**1.8057×**) | **2.2643×** (**0.9900×**) | **1.2245×** (**1.4099×**) | `0.9927×` |
| **`x86_64_v2`** | **2.1515×** | **1.2978×** | **7.0988×** (**1.4162×**) | **1.3656×** (**1.0393×**) | **1.1945×** (**1.4145×**) | `0.9973×` |
| **`baseline`** | **1.3056×** | **1.3314×** | **1.0026×** (**1.6493×**) | **1.9019×** (**1.1551×**) | **1.0412×** (**1.2507×**) | `0.9970×` |

### 3.2 `x86_64_v3` 与 `x86_64_v2` 逐内核四核几何均值明细

| 内核 | `v3` 4 核 `HEAD/Cand` | `v3` 4 核 `bestHW/Cand` | `v2` 4 核 `HEAD/Cand` | `v2` 4 核 `bestHW/Cand` | `baseline` 4 核 `HEAD/Cand` (`bestHW/Cand`) |
|---|---:|---:|---:|---:|---:|
| `lut1_u8x8` | **9.12×** | **1.95×** | **6.82×** | **1.59×** | 1.00× (1.60×) |
| `lut1_u8x16` | **3.08×** | **1.70×** | **2.14×** | **1.83×** | 1.00× (1.59×) |
| `lut1_u8x32` | **1.45×** | **1.94×** | **12.65×** | **1.39×** | 1.00× (1.59×) |
| `lut1_u8x64` | **1.47×** | **1.75×** | **6.89×** | **1.25×** | 1.00× (1.68×) |
| `lut2_u8x8` | **32.99×** | **1.88×** | **26.12×** | **1.60×** | 1.00× (1.68×) |
| `lut2_u8x16` | **3.07×** | **1.94×** | **1.84×** | **1.33×** | 1.00× (1.66×) |
| `lut2_u8x32` | **1.49×** | **1.76×** | **13.71×** | **1.23×** | 1.00× (1.66×) |
| `lut2_u8x64` | **1.36×** | **1.55×** | **7.70×** | **1.16×** | 1.02× (1.74×) |
| `satabs_i8x16` | **2.41×** | **1.00×** | **1.16×** | **1.00×** | **1.77×** (**1.00×**) |
| `satabs_i8x32` | **2.05×** | **1.00×** | **1.19×** | **1.00×** | **1.65×** (**1.02×**) |
| `satabs_i16x8` | **2.01×** | 0.97× | **1.13×** | 0.86× | **1.47×** (0.97×) |
| `satabs_i16x16` | **1.83×** | 0.87× | **1.40×** | **1.33×** | **1.53×** (**1.24×**) |
| `satabs_i32x4` | **3.38×** | **1.17×** | **1.41×** | 0.84× | **1.70×** (**1.18×**) |
| `satabs_i32x8` | **3.23×** | 0.98× | **1.65×** | **1.13×** | **1.92×** (**1.42×**) |
| `satabs_i64x2` | **2.33×** | **1.02×** | **1.45×** | 0.99× | **2.82×** (**1.23×**) |
| `satabs_i64x4` | **1.48×** | **1.00×** | **1.64×** | **1.24×** | **2.84×** (**1.26×**) |
| `popcnt_u8x32` | **1.00×** | **1.00×** | **1.00×** | **1.03×** | 1.00× (1.03×) |
| `popcnt_u16x8` | **1.22×** | **1.19×** | **1.20×** | **1.21×** | 1.00× (1.20×) |
| `popcnt_u16x16` | **1.26×** | **1.24×** | **1.24×** | **1.28×** | 1.00× (1.28×) |
| `popcnt_u32x4` | **1.46×** | **1.52×** | **1.36×** | **1.45×** | **1.11×** (**1.23×**) |
| `popcnt_u32x8` | **1.49×** | **1.58×** | **1.48×** | **1.58×** | **1.12×** (**1.24×**) |
| `popcnt_u64x4` | **1.01×** | **2.23×** | **1.00×** | **2.16×** | 1.03× (**1.53×**) |
| `bswap_u16x16` | 0.99× | 0.92× | 0.98× | **1.72×** | 1.00× (1.02×) |
| `bswap_u32x8` | **1.00×** | **1.00×** | **1.01×** | **1.32×** | **1.62×** (**1.20×**) |
| `bswap_u64x4` | **1.01×** | 0.98× | 0.95× | **1.69×** | **2.18×** (**1.26×**) |

## 4. 四档位严格 ISA 审计与 QEMU 保护页验证

1. **`isa_audit.x86.verify` 四档位严格审计**（见 `lookup_bitops_x86.tar.gz` 内 `isa_audit.json`）：
   - `baseline`（37 函数，3,140 条指令）：**PASS**
   - `x86_64_v2`（37 函数，684 条指令）：**PASS**
   - `baseline+avx2+popcnt`（37 函数，447 条指令）：**PASS**
   - `x86_64_v3`（37 函数，447 条指令）：**PASS**
   - 3 项跨档位负向检查与 `tools/check_lookup_codegen.py` 五档位检查全部通过。
2. **QEMU 8.2.2 保护页验证**（`tests/guard_pages.zig` 含新增 `map_zip_guard_pages.zig` 的 `tableLookup`/`tableLookup2`/`saturatingAbs`/`popCount`/`byteSwap` 页边测试）：
   - `-mcpu=x86_64_v3` on `-cpu Haswell`：**46/46 全部通过**
   - `-mcpu=x86_64_v2` on `-cpu Nehalem`：**44/44 通过**（2 项 AVX2 专属跳过）
   - `-mcpu=baseline` on `-cpu qemu64`：**44/44 通过**（2 项 AVX2 专属跳过）
