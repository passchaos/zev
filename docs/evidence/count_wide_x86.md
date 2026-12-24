# 16/32/64 位多宽度 AVX2/SSE2 `z.countIf` 证据

- **基线提交**：`abe3df6`
- **新增 / 修改文件**：
  - `src/ops/count_wide_x86.zig`（441 行，新增内聚模块）
  - `src/algorithms.zig`（+2 行：宽类型 `countIf` 分派）
  - `src/count_wide_tests.zig`（260 行，新增单元测试）与 `src/core_tests.zig`（+1 行）
  - `tests/count_wide_guard_pages.zig`（118 行，新增保护页测试）与 `tests/guard_pages.zig`（+1 行）
- **归档原始包**：`docs/evidence/count_wide_x86_screen.tar.gz`（含 4 核对齐 803,520 行 / 非对齐原始 CSV、反汇编对照与严格 ISA 审计 JSON）。

## 1. 实现要点

1. **4 路向量 lane 累加（`vpsubw`/`vpsubd`/`vpsubq`）**：
   - 将原 `algorithms.zig` 逐向量 `vextracti128 + vpacksswb + vpmovmskb + popcnt + addq`（16 位）或 `vmovmskps/pd + popcnt + addq`（32/64 位）移出热循环，直接将 `-1`/`0` 比较掩码向 4 个独立 YMM 累加器做 `acc -%= mask`。
   - 基址指针寻址（零 SIB 编码），16 位采用 4 向量（128B，`disp8`）主循环、32/64 位采用 8 向量（256B）主循环；顶层单次 `src.len <= 8*N` 判断直通批量路径。
2. **零 `vpermq` 短/中长度（`0..8*N`）精确界内计数**：
   - `< N` 采用 16B XMM 与 `loadPair16` 重叠加载，保证馈入 `predicate` 的每个 lane 均为真实输入元素（零合成元素、零越界读）。
   - `1..8*N` 使用纯 lane 内 `vpackssdw`/`vpacksswb`/`vpmovmskb`/`vmovmskps` + 合并 `popcnt`，目标对象零 `vpermq`。
3. **无溢出叶子快路径与冷尾刷出**：
   - 16 位单趟上限 `8190 * 4*N = 524,160` 项（最大单 lane 和 `32,763 <= maxInt(i16)`），由 `vpmaddwd(..., 1)` + `@reduce(.Add)` 归约；32 位上限 `2^26 * 4*N = 2^31` 项；64 位永不溢出。超长输入尾调用 `noinline countHugeTail`，保持热路径零栈帧保存。
   - `src.len >= 64*N` 启用 32B 对齐序言消除跨缓存行读惩罚。
   - SSE2（`baseline` / `x86_64_v2`）启用 16 位 `psubw + pmaddwd`；32/64 位在无 AVX2 时回退默认路径。

## 2. 四核同 ELF 独立复算（`x86_64_v3`, ReleaseFast）

- **对照**：同一 ELF 内联结 HEAD（`abe3df6`）、Candidate、真实 A/A（`head_a`/`head_b`）、固定版本 Highway（`cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，Clang-21 与 GCC-13 的 `CountIf`/`CountTrue` 共 4 路）及 Fearless（`fearless_simd 0.4.1`，支持 `u16/i16/u32/i32/f32/f64`）。
- **配置**：绑核 P 核 `6, 12` 与 E 核 `18, 20`，覆盖 8 类型 × 3 谓词（`eq, gt, lt`）× 18 长度（`0..65536`），正反双序 `fwd`/`rev`，3 进程 × 20 轮/核（对齐共 **803,520** 行 / 1,728 单元）。
- **A/A 校准**：对齐全局中位数 **`1.0000`**（几何均值 **`1.0001`**）。
- **达标率（`>= 0.97×`）**：
  - 对齐（`offset=0`）：对 HEAD **`1,716/1,728`（99.3%）**，对 4 路最快 Highway **`1,652/1,728`（95.6%）**，对 Fearless **`1,296/1,296`（100.0%）**。
  - 非对齐（`offset=1`）：对 HEAD **`1,716/1,728`（99.3%）**，对最快 Highway **`1,665/1,728`（96.4%）**，对 Fearless **`1,295/1,296`（99.9%）**。

### 对齐（`offset=0`）各类型四核及 P/E 分核几何均值（`> 1.00×` 表示 Candidate 更快）

| Type | 4 核 HEAD/c | 4 核 HW\*/c | 4 核 `>=64` HW\*/c | 4 核 FS/c | P 核 HW\*/c | P 核 `>=64` HW\*/c | E 核 HW\*/c | E 核 `>=64` HW\*/c |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `u16` | **1.65×** | **1.34×** | **1.34×** | **1.91×** | 1.42× | 1.49× | 1.27× | 1.20× |
| `i16` | **1.77×** | **1.36×** | **1.45×** | **2.01×** | 1.42× | 1.58× | 1.31× | 1.33× |
| `u32` | **1.46×** | **1.16×** | **1.07×** | **1.57×** | 1.18× | 1.06× | 1.14× | 1.07× |
| `i32` | **1.50×** | **1.16×** | **1.07×** | **1.72×** | 1.17× | 1.06× | 1.15× | 1.09× |
| `f32` | **1.55×** | **1.16×** | **1.09×** | **1.65×** | 1.15× | 1.09× | 1.17× | 1.08× |
| `u64` | **1.39×** | **1.17×** | **1.03×** | n/a | 1.20× | 1.04× | 1.14× | 1.02× |
| `i64` | **1.35×** | **1.12×** | **1.01×** | n/a | 1.13× | 1.00× | 1.10× | 1.01× |
| `f64` | **1.49×** | **1.14×** | **1.03×** | **1.73×** | 1.14× | 1.04× | 1.14× | 1.02× |

非对齐（`offset=1`）下 4 核 `>=64` 对最快 Highway 进一步升至：`u16 1.39×`、`i16 1.56×`、`u32 1.12×`、`i32 1.16×`、`f32 1.17×`、`u64 1.08×`、`i64 1.06×`、`f64 1.10×`。

## 3. 正确性、保护页与四档位严格 ISA 审计

- **工作区全量验证**：`zig build test -Doptimize=ReleaseSafe`、`test-core test-memory`（`ReleaseFast`、`baseline`、`x86_64_v2`）及 `test-aarch64-compile test-riscv64-compile check-cross` 全通过；含 `u16/i16` 跨 524,160 / 1,100,037 刷出边界与零值即 panic 谓词测试。
- **QEMU 8.2.2 Haswell 保护页**：`x86_64_v3` 与 `baseline+avx2+popcnt` 均通过全部 **31/31** 上下 `PROT_NONE` 保护页测试（含 530,000 项 `u16/i16` 页边跨刷出测试）。
- **工作区严格 ISA 审计（`isa_audit.x86.verify`，`allow_xgetbv=False`）**：
  - `baseline`：21 闭包函数 / 2,926 条指令 **PASS**（零 `popcnt`/`avx`）
  - `x86_64_v2`：21 闭包函数 / 2,580 条指令 **PASS**（零 `avx`）
  - `baseline+avx2+popcnt`：21 闭包函数 / 6,280 条指令 **PASS**（零 `bmi`/`bmi2`）
  - `x86_64_v3`：21 闭包函数 / 6,162 条指令 **PASS**
  - 3 组跨档位负例（`v2` on `baseline`、`avx2+popcnt` on `v2`、`v3` on `avx2+popcnt`）均正确拒绝。
