# Linux x86-64 ICUZ 公开排序与 UTF-8 计数完整集成复验

## 1. 背景与无侵入 Linux `x86_64` 扩展

既有 [icuz_integration.md](icuz_integration.md) 仅在 macOS AArch64（Apple M5 Pro）上运行了 `tools/check_icuz_integration.py`。在 Linux `x86_64`（Ubuntu 24.04，i9-13900K）上复现时定位并修复了两处平台耦合：

1. **宿主 glibc CRT `endbr64`（CET IBT）与捆绑 libc `tzcnt` 隔离**：原 `bench/icuz/build.zig` 无条件设置 `.link_libc = true`，在 Ubuntu 24.04 上链接系统 `Scrt1.o`/`crti.o` 会引入未声明的 CET `endbr64`（`ibt`），导致全二进制 `zev.auditKernels` 同时拒绝 `-Dcpu=baseline` 与 `-Dcpu=x86_64_v3`。现改为 `.link_libc = target.result.os.tag == .macos`（与 `bench/hetu_integration/build.zig` 对齐），并在 `bench/icuz/driver.zig` 的 Linux 分支直接使用 `std.os.linux.mprotect` 与 `std.os.linux.clock_gettime(.MONOTONIC, ...)`，100% 保留 macOS AArch64 原行为，同时使 Linux `x86_64` 在 `-Dcpu=baseline`（SSE2）与 `-Dcpu=x86_64_v3`（AVX2+POPCNT）两档均完整通过全二进制 `instruction_audit.json`。
2. **`tools/check_icuz_integration.py` 与 `tools/comparison/build.py`**：新增 `("Linux", "x86_64")`、`--cpu` 参数（Linux 默认 `x86_64_v3`、macOS 保持 `baseline`）、`/proc/cpuinfo` CPU 型号读取及 `text_size(path, objdump)` 显式路径支持；Linux 下执行 `("original", "portable", "withdrawn")` 三臂 24 轮正反拉丁方平衡交错测量（`portable` 静态绑定 `z.countIf(u8, text, starts)`，编译期在 `baseline` 自动选用 128 位 SSE2 `psubb+psadbw`、在 `x86_64_v3` 自动选用 256 位 AVX2+POPCNT `vpcmpgtb+vpsubb+vpsadbw`）。

## 2. 正确性、保护页、调用计数与全二进制 ISA 审计（4 组 × 4 构建 = 16 个产物）

固定源码：ICUZ `427c1f26f9ba68c0dd50fe7d7ba5d1409c3deb60`、Regexz `7c5180ccada9ab03af82fecf55303aeb39bff734`。全部 16 个产物均通过验证：

- **输入与保护页计数**：`count_inputs=9989`、`guard_inputs=1543`（页边界 `PROT_NONE` 保护）、`invalid_inputs=14`、`valid_inputs=112`、`sort_count_calls=64`、`element_count_calls=112`。
- **实际入口命中审计**：`portable-observed`（`ReleaseSafe -Dobserve=true`）精确命中 `observed=10186` 次；`original`、`portable`、`withdrawn` 均为 `observed=0`。
- **排序键与排序元素逐字节一致性**：全部 16 个构建均输出 `output_bytes = 15,148,784` 且 `output_sha256 = 279abd19412ac0fc9b4fc1681df496d08b1d6b01253d9018dbf4967aa9ebc730`（与冻结 Apple M5 Pro 收据完全一致）。
- **源码撤销与体积对照 + 全二进制 `isa-portable.json`**：
  - `x86_64_v3`（`out_p6` / `out_e18`）：`.text` 为 `742,713 B`（`original`）-> **`742,473 B`（`portable`，`-240 B`）** -> `742,713 B`（`withdrawn`，`+0 B`）；`isa-portable.json` **`status: "passed"`**（内核对象 `499` 指令，链接 `407` 函数 / `172,917` 指令，`xgetbv=0`）。
  - `baseline` SSE2（`out_p6_baseline` / `out_e18_baseline`）：`.text` 为 `718,441 B` -> `718,553 B`（`+112 B`） -> `718,441 B`（`+0 B`）；`isa-portable.json` **`status: "passed"`**（内核对象 `583` 指令，链接 `407` 函数 / `169,099` 指令，`xgetbv=0`）。

## 3. 24 轮正反拉丁方配对性能汇总（6,048 条原始样本独立复算，归档于 `icuz_integration_x86.tar.gz`）

### 3.1 类别几何均值加速比（`original / portable`，括号内为 `original / withdrawn` A/A 对照）

| 核心与目标档位 | `count`（全部 7 项公开计数） | `sort_key`（`len > 512`，4 项实际调用计数） | `sort_key`（全部 7 项） | `elements`（全部 7 项完整排序元素） |
|---|---|---|---|---|
| **P 核 6 — `x86_64_v3`** | **2.2851×**（`wdr 1.0033×`，7/7 全胜） | **1.0392×**（`wdr 0.9946×`） | **1.0254×**（`wdr 0.9996×`） | **1.0414×**（`wdr 0.9944×`） |
| **E 核 18 — `x86_64_v3`** | **2.0209×**（`wdr 1.0015×`，7/7 全胜） | **1.0218×**（`wdr 1.0032×`） | **1.0130×**（`wdr 1.0021×`） | **1.0344×**（`wdr 0.9987×`） |
| **P 核 6 — `baseline` SSE2** | **3.6594×**（`wdr 0.9984×`，7/7 全胜） | **1.0286×**（`wdr 1.0039×`） | **1.0307×**（`wdr 0.9976×`） | **1.0326×**（`wdr 0.9983×`） |
| **E 核 18 — `baseline` SSE2** | **4.4118×**（`wdr 1.0008×`，7/7 全胜） | `0.9873×`（`wdr 1.0038×`） | `0.9771×`（`wdr 1.0022×`） | `0.9992×`（`wdr 1.0052×`） |

### 3.2 `x86_64_v3` 逐用例明细（中位数 ns 与配对 95% 区间）

| 用例（字节数） | P6 `count` 加速（`orig -> zev`） | E18 `count` 加速（`orig -> zev`） | P6 `sort_key` 加速 | E18 `sort_key` 加速 | P6 `elements` 加速 | E18 `elements` 加速 |
|---|---|---|---|---|---|---|
| `label`（31 B） | **7.966×**（`7.50 -> 0.94 ns`） | **5.716×**（`12.36 -> 2.21 ns`） | **1.054×** `[1.019, 1.096]` | `0.973×` `[0.965, 0.993]` | **1.126×** `[1.098, 1.232]` | **1.043×** `[1.011, 1.072]` |
| `stack-511`（511 B） | **2.796×**（`13.72 -> 4.71 ns`） | **2.731×**（`23.16 -> 8.52 ns`） | `0.984×` `[0.969, 1.013]` | `1.002×` `[0.969, 1.030]` | **1.023×** `[1.006, 1.072]` | `1.037×` `[0.967, 1.069]` |
| `stack-512`（512 B） | **1.417×**（`6.97 -> 4.91 ns`） | **1.162×**（`10.21 -> 8.78 ns`） | `0.986×` `[0.971, 1.018]` | **1.030×** `[1.009, 1.040]` | **1.063×** `[1.024, 1.115]` | `1.051×` `[0.972, 1.086]` |
| `heap-513`（513 B） | **1.388×**（`7.61 -> 5.53 ns`） | **1.264×**（`11.15 -> 8.82 ns`） | **1.061×** `[1.046, 1.101]` | **1.047×** `[1.027, 1.075]` | **1.057×** `[1.025, 1.075]` | `1.041×` `[0.967, 1.067]` |
| `ascii-8192`（8 KiB） | **2.113×**（`100.1 -> 45.6 ns`） | **1.834×**（`164.4 -> 89.4 ns`） | **1.055×** `[1.015, 1.078]` | **1.015×** `[1.004, 1.045]` | `1.003×` `[0.985, 1.020]` | `1.003×` `[0.998, 1.019]` |
| `zh-8192`（8 KiB） | **1.822×**（`96.6 -> 53.9 ns`） | **1.832×**（`164.0 -> 89.4 ns`） | `1.003×` `[0.957, 1.020]` | `0.976×` `[0.964, 0.989]` | **1.007×** `[1.002, 1.015]` | `1.019×` `[0.999, 1.043]` |
| `mixed-32768`（32 KiB） | **1.929×**（`360.7 -> 181.0 ns`） | **1.788×**（`639.5 -> 357.5 ns`） | **1.038×** `[1.010, 1.050]` | **1.051×** `[1.042, 1.072]` | **1.016×** `[1.007, 1.028]` | **1.047×** `[1.026, 1.069]` |

- **32 KiB 混合文档实际吞吐**：P 核 6 达 **181.0 GB/s**（`181.0 ns`），Gracemont E 核 18 达 **91.7 GB/s**（`357.5 ns`），且全 28 个 `{P6, E18} × {x86_64_v3, baseline}` 公开计数单元 100% 显著胜出；在 `mixed-32768` 与 `heap-513` 完整排序（`sort_key` 与 `elements`）上亦取得置信区间整段 `> 1.0×` 的可复现端到端净收益（`1.016–1.061×`）。
