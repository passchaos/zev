# Linux x86-64 Vort 完整格式调用（stored-gzip 与 VHDX）双档生产集成复验

## 1. 背景与无侵入 Linux `x86_64` 扩展

既有 [vort_format_integration.md](vort_format_integration.md) 仅覆盖 macOS AArch64（Apple M5 Pro PMULL）。本轮将隔离接入框架无侵入扩展至 Linux `x86_64`（100% 保留 Darwin AArch64 默认目标 `baseline+aes+crc` 与 `pmull` 命名，新增 5 项单测 `tools/test_vort_integration.py`，全套 Python 单元测试增至 `118/118`）：

- `bench/vort_integration/kernels.zig`（18 行）：按编译目标自动将 `aarch64` 路由至 `crc.ieeePmull`/`crc.castagnoliPmull`，将 `x86_64` 路由至 `crc.ieeePclmul`/`crc.castagnoliPclmul`（在 `x86_64_v3+vpclmulqdq` 上自动启用 256 位 `VPCLMULQDQ` + 3 路混合折叠，在 `x86_64_v3+pclmul` 上自动启用 128 位 8 路 `PCLMUL` + `SSE4.2`）。
- `bench/vort_integration/build.zig`（66 行）与 `tools/benchmark_vort_integration.py`（263 行）：新增 `.pclmul` 后端与 `--cpu` 参数（Linux 检测 `/proc/cpuinfo` 同时具备 `avx2` + `vpclmulqdq` 时默认 `x86_64_v3+vpclmulqdq`，否则默认 `x86_64_v3+pclmul`）。
- **透明记录的全二进制 ISA 审计约束**：显式尝试 `-Dcpu=x86_64_v2+pclmul`（不含 `bmi`）时，全二进制 `zev.auditKernels` 会如实拒绝——原因是 **Vort 自身未改动的 `vhdx.archive.Archive.init`** 使用 `@ctz`，被 Zig 0.16 LLVM 编码为 `tzcntl`/`tzcntq`（`missing: ['bmi']`，与此前 Linux `hetu_integration` 在非 BMI 档位遇到的一致）。因此 Linux 全二进制严格审计默认对齐 `x86_64_v3+pclmul` 与 `x86_64_v3+vpclmulqdq` 两档。

## 2. 正确性、损坏拒绝、入口命中与全二进制 ISA 审计（4 组 × 4 构建 = 16 个产物）

固定源码：Vort `e3146d052d12469dee4a54a6524ccc883a14225b`（只读 `git archive` 快照，仅在 `src/checksum.zig` 两个入口加编译期开关）。全部 16 个构建产物通过校验：

- **解码逐字节一致与损坏拒绝**：3 份真实文档与 `127/128/129` 字节边界 stored-gzip wire 经 Python `gzip` 独立核对并全部拒绝单比特尾部校验损坏（`ChecksumMismatch`）；QEMU 9.2 dynamic VHDX 32 KiB 全盘解码摘要均为 `0dcde7c94a6d08ba49304eb929e45dbf9460e018db91060efd692cd516750824`（与 Apple M5 Pro 收据逐字符一致），`readRangeInto` 4 KiB 匹配全盘前缀，双 Header 损坏与双 Region 表损坏均拒绝打开（`InvalidVhdx`）。
- **实际入口命中审计**：`observed` 构建精确命中 `vhdx=1, readme=4, roadmap=30, gzip_127=0, gzip_128=1, gzip_129=1, vhdx_open=3`；`original`/`pclmul`/`withdrawn` 均为 `0`。
- **体积与全二进制 `instruction_audit.json`**：
  - `x86_64_v3+vpclmulqdq`：`.text` `427,789 B -> 431,949 B`（`+4,160 B`），撤销版 `427,789 B`（`+0 B`）；`isa.status = "passed"`，`xgetbv = 0`。
  - `x86_64_v3+pclmul`：`.text` `427,789 B -> 429,645 B`（`+1,856 B`），撤销版 `427,789 B`（`+0 B`）；`isa.status = "passed"`，`xgetbv = 0`。

## 3. 四组 24 轮正反拉丁方配对实测汇总（2,304 条原始样本独立复算，归档于 `vort_format_integration_x86.tar.gz`）

计时包含完整格式解析、校验和与内存解码写入（VHDX 另测打开后 `readRangeInto` 4 KiB），每组 24 轮正反轮转（576 样本），全部 32 项撤销版 A/A 对照落在 `0.995–1.008×`：

### 3.1 `x86_64_v3+vpclmulqdq`（256 位 `VPCLMULQDQ` + 3 路混合折叠）

| 生产入口与输入 | P 核 6 原版 -> Zev | P 核 6 配对加速 `[95% CI]` | E 核 18 原版 -> Zev | E 核 18 配对加速 `[95% CI]` |
|---|---:|---:|---:|---:|
| **VHDX 打开（`vhdx_open`）** | `121.06 µs -> 0.909 µs` | **133.03×** `[120.98, 137.25]` | `123.61 µs -> 1.835 µs` | **67.26×** `[67.11, 67.34]` |
| **VHDX 打开并读 4 KiB（`vhdx_read`）** | `121.21 µs -> 0.950 µs` | **127.42×** `[99.50, 128.93]` | `120.97 µs -> 1.913 µs` | **63.41×** `[63.35, 63.49]` |
| stored-gzip `vhdx`（3,530 B） | `128.5 ns -> 78.1 ns` | **1.647×** `[1.641, 1.650]` | `193.8 ns -> 175.9 ns` | **1.103×** `[1.101, 1.105]` |
| stored-gzip `readme`（223,082 B） | `9.83 µs -> 6.82 µs` | **1.454×** `[1.443, 1.501]` | `12.75 µs -> 12.41 µs` | **1.020×** `[1.019, 1.023]` |
| stored-gzip `roadmap`（1,959,410 B） | `125.44 µs -> 100.24 µs` | **1.269×** `[1.252, 1.287]` | `184.48 µs -> 186.35 µs` | `0.994×` `[0.992, 0.994]` |
| stored-gzip `gzip_128`（128 B） | `10.3 ns -> 9.5 ns` | **1.107×** `[1.089, 1.124]` | `23.7 ns -> 18.8 ns` | **1.271×** `[1.258, 1.280]` |
| stored-gzip `gzip_129`（129 B） | `10.9 ns -> 9.7 ns` | **1.129×** `[1.120, 1.141]` | `26.5 ns -> 19.3 ns` | **1.370×** `[1.354, 1.383]` |
| stored-gzip `gzip_127`（127 B，未走 Zev） | `34.0 ns -> 34.3 ns` | `0.989×` `[0.979, 0.990]` | `47.4 ns -> 48.4 ns` | `0.981×` `[0.980, 0.983]` |

### 3.2 `x86_64_v3+pclmul`（128 位 8 路 `PCLMUL` + `SSE4.2` 对照）

| 生产入口与输入 | P 核 6 原版 -> Zev | P 核 6 配对加速 `[95% CI]` | E 核 18 原版 -> Zev | E 核 18 配对加速 `[95% CI]` |
|---|---:|---:|---:|---:|
| **VHDX 打开（`vhdx_open`）** | `117.08 µs -> 1.870 µs` | **59.61×** `[58.57, 61.61]` | `120.71 µs -> 2.290 µs` | **52.76×** `[52.60, 52.91]` |
| **VHDX 打开并读 4 KiB（`vhdx_read`）** | `114.29 µs -> 1.918 µs` | **57.06×** `[56.85, 57.32]` | `120.80 µs -> 2.386 µs` | **50.67×** `[50.64, 50.73]` |
| stored-gzip `vhdx`（3,530 B） | `121.4 ns -> 103.4 ns` | **1.173×** `[1.170, 1.176]` | `193.6 ns -> 171.2 ns` | **1.131×** `[1.129, 1.132]` |
| stored-gzip `readme`（223,082 B） | `9.59 µs -> 9.42 µs` | **1.018×** `[1.015, 1.020]` | `12.64 µs -> 12.39 µs` | **1.019×** `[1.018, 1.021]` |
| stored-gzip `roadmap`（1,959,410 B） | `116.70 µs -> 115.35 µs` | **1.009×** `[1.008, 1.011]` | `184.53 µs -> 185.59 µs` | `0.995×` `[0.993, 0.996]` |
| stored-gzip `gzip_128` / `129` | `9.6/10.7 -> 9.2/9.8 ns` | **1.061× / 1.081×** | `23.5/26.0 -> 16.4/17.4 ns` | **1.434× / 1.494×** |

**微架构归因**：Vort 自身在 x86-64 上 `crc32UpdateBest` 已内置 128 位 `PCLMUL`，因此 128 位对照下大文档 stored-gzip 仅提升 `1.01–1.17×`；升级到 Zev 256 位 `VPCLMULQDQ` 后，即使包含完整格式解析与 `memcpy` 写盘，P 核 6 仍在 3.5 KiB / 223 KiB / 1.96 MiB 三份真实文档上取得 **1.647× / 1.454× / 1.269×** 的整流程净加速（E 核 18 在 1.96 MiB 处受 Gracemont L2/内存拷贝带宽主导，稳定于 `0.994×` 持平）；而对 Vort 标量 `Crc32C` 的 VHDX 打开与读取，Zev 在 P 核 6 取得 **133.03×（0.91 µs）/ 127.42×（0.95 µs）** 加速，在 E 核 18 取得 **67.26× / 63.41×** 加速。
