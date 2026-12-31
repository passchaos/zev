# AVX2 64/32 位寄存器展开与四通道 `Mask` 零栈写（SROA）优化

基线 `6151475`。本轮针对两个长期遗留的寄存器展开与掩码落栈缺口——(1) 4-lane 64 位长位图循环（曾因公开 `Mask.Of(D)` 每块 `movb -0x1(%rsp)` 栈写，P 核 `chicago` / `4096-4` 仅 `0.791–0.799×` Highway）；(2) 8-lane 32 位寄存器展开 P 核向量谓词（曾 `0.913–0.975×` Highway）——实施无新公开类型、100% 保持既有 `Mask.lanes` 内存布局与公开可变性的修复与直接控制表替换。

## 根因与保留方案

1. **4-lane `Mask.Of(D)` 整字节写入解除 LLVM SROA 阻塞（`src/mask.zig`, `src/block.zig`）**：
   - Zig 0.16 / LLVM 21 对 `@Vector(4, bool)` 构造生成 `store i4` 到 1 字节 alloca 再按 `i8` 读取，导致 SROA 失败并在每个块留下 `movb -0x1(%rsp)`（甚至把 `D.select(D.lt(a, b), y, n)` 劣化为 20 条指令）。
   - 新增 `Mask.Of(D).wrap(lanes)` 与 4-lane `fromBits` 整字节写路径（仅在 `!@inComptime() and native_bits and D.N == 4` 下将高四位清零后的 `u8` 写入 1 字节 `Mask` 槽，编译期断言 `@sizeOf == 1 and @alignOf == 1`），`splat`/`andWith`/`orWith`/`xorWith`/`invert` 与 `Block` 全部六种比较统一经 `Mask.wrap` 返回。
   - **反汇编验证**：`select_f64_lt` 缩至仅 **`vcmpltpd + vblendvpd` 两条核心指令**，`expand_u64` 仅 **`vmovaps + vpermps + vblendvps`**，零栈写、零 `movb -0x1(%rsp)`，同时完整保留 `Mask.lanes` ABI、直接修改 `.lanes[i]` 语义与 `comptime`/baseline 行为（新增 `src/mask_tests.zig` 逐位可变性与谓词回归测试）。
2. **64 位与 32 位寄存器展开全宽 64B 对齐直接控制表（`src/ops/expand_qword_x86.zig`, `src/ops/expand_x86.zig`）**：
   - `expand_qword_x86.zig`：`register_controls` 与 `suffix_controls` 改为 64B 对齐 512 B `[16]Dwords` 直接表（非选中 lane 存 `-1`），移除 Port 5 `VPMOVSXBD` 与内联 `asm("")` 屏障，保留紧凑 128 B `load_controls`。
   - `expand_x86.zig`：`expandDwords` 改为 100% 无分支、零内联汇编的 8 KiB `align(64)` `[256]Dwords` 表（`shll $5 + vmovaps + vpermps + vblendvps`）；`loadDwords`（`expandLoad`）指令序列与 `9a352bd` 逐指令一致。
3. **被否决方案（保留负证据）**：
   - `D5a/b/c`（`if (bits == 255)` 分支）：在 256 块基准看似超过 Highway，但 16,384 块流式 `perf stat` 在 92% IID 密度下暴露 **2.2× 分支误预测悬崖**（`16.59` vs `7.49 cyc/blk`），坚决淘汰。
   - `D9/D10`（经 `mask.lanes` 直接 `@select`）：虽将 P 核 `i32_lt`/`f32_lt` 推至 `1.00–1.01×`，但将 `bitmap` 从 `1.21×` 退化至 `0.94–0.97×` P 核与 `1.14×` E 核，淘汰。
   - `D3`（1 KiB nibble 表）、`D11/D12/D15a`（无分支 lane-7 XOR 修正）、`D2`（内联汇编 `vpcmpgtd`）均实测退化而淘汰。

## 四核原始 CSV 独立重算结果（CPU 6, 12, 18, 20 × 3 进程 × 24 轮，同 ELF 对照 Highway `cf2ce3b1`）

### 1. 4-lane 64 位展开（`compare` + `predicates`，A/A `0.999–1.001`）

| 场景 | P 核 (6,12) `HW/cand`（相对旧版 `HEAD/cand`） | E 核 (18,20) `HW/cand` |
|---|---:|---:|
| **`register chicago`** | **1.635–1.636×**（**2.04–2.05×**，此前 `0.799×`） | **3.611–3.630×** |
| **`register 4096-4`** | **1.545–1.682×**（**1.95–3.62×**，此前 `0.791×`） | **3.629–3.630×** |
| `register 256-*` / `cudf_*` | **2.117–2.239×**（1.23–1.30×） | **3.600–3.629×** |
| `load chicago` / `4096-4` | **1.469–1.554×**（1.14–2.38×） | **2.810–2.929×** |
| `predicates bitmap` / `f64_lt` | GM **1.790×** / **1.667×**（+11–25%） | GM **3.300×** / **1.977×** |
| `predicates i64_lt` / `u64_lt` | GM **1.192×** / **1.199×**（+6–8%） | GM **2.028×** / **1.797×** |

### 2. 8-lane 32 位寄存器展开（正/反双链接顺序，A/A `0.997–1.001`）

| 谓词模式 | P 核正/反 `HW/cand` GM（`HEAD/cand` GM） | E 核正/反 `HW/cand` GM（`HEAD/cand` GM） |
|---|---:|---:|
| `bitmap` | **1.346× / 1.330×**（1.045–1.046×） | **2.209× / 2.210×**（1.194–1.196×） |
| `f32_lt` | **1.004× / 1.004×**（1.075–1.080×） | **1.204× / 1.206×**（1.151–1.153×） |
| `u32_lt` | **0.993× / 0.999×**（1.025–1.028×） | **1.206× / 1.205×**（1.136–1.137×） |
| `i32_lt` | **0.984× / 0.985×**（1.006–1.020×） | **1.208× / 1.210×**（1.141–1.143×） |

### 公开保留的负条件、验证与严格 ISA 审计

- **残余边界**：在保持 8-lane 32 位寄存器展开 100% 无分支与 `bitmap` 1.33–1.35×（P 核）/ 2.21×（E 核）大幅领先的前提下，P 核 `i32_lt` 几何平均为 `0.984–0.985×`（`0.955–1.006×`），`u32_lt` 为 `0.993–0.999×`（较旧版均有提升，距离 Highway 仅 `0.006–0.012 ns`）。
- **验证与 ISA**：
  - `zig build test -Doptimize=ReleaseSafe`、`zig build test-core test-memory -Doptimize=ReleaseFast`、`zig build test-core test-memory -Doptimize=ReleaseSafe -Dcpu=baseline`、`test-aarch64-compile test-riscv64-compile check-cross` 全通过；
  - 真机与 **QEMU 8.2.2**（`-cpu Haswell`）通过 21/21 `tests/guard_pages.zig` 与新增 `legacy four-lane qword mask` 测试；
  - 仓库 `isa_audit` 确认 `probe-v3.o`（5 函数 121 指令）仅需 `['avx', 'avx2', 'popcnt']`（无 AVX-512，剔除 AVX2 严格拒绝），`probe-base.o`（4 函数 320 指令）仅需 `['cmov', 'sse', 'sse2']`。

[四核原始 CSV、反汇编与仓库 ISA 报告](archives.md) (`expand_load/register-sroa-direct-screen.tar.gz`)。
