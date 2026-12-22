# FreeBSD amd64 的 direct 消费证据

使用原版 Zig 0.16.0 和 `x86_64-freebsd -Dcpu=baseline` 构建 Debug、ReleaseSafe 两份消费程序。`addKernels` 使用 `.auto`，清单也声明了 x86_v3，FreeBSD 生成 `direct/unsupported_platform`。程序同时验证直接入口和具名 Plan 入口，只使用编译基线。两份基线对象及最终 ELF 均通过严格指令审计。

消费程序使用标准 C 启动、显式 panic 处理、函数分段和链接 GC。panic 处理写出消息并退出，两个优化档都验证实际失败路径。链接程序由 FreeBSD 系统动态加载器启动，客体中的 `ldd` 显示实际加载 `/lib/libc.so.7`。Zev 审计覆盖生成对象和消费 ELF。系统库的行为证据来自无 BMI 客体的实际执行。

QEMU 11.2.0 启动 SHA-256 固定的 FreeBSD 14.4-RELEASE 官方 boot-only 介质。ISO 副本只映射串口配置、执行脚本及测试产物，启动后由客体重新计算 ELF 的 SHA-256 并与审计报告核对。两个优化档都报告 CPUID 无 BMI，各执行 8,320 组长度和地址偏移差分、16,640 次观测入口、193 个单 lane 饱和运算及一次 panic 退出。单 lane 写入检查相邻字节保持原值。模拟结果仅用于行为证据。[实测摘要](freebsd_direct/summary.json) · [完整启动及审计报告](freebsd_direct/execution.json.gz)

默认 Zig 启动的两份 ReleaseSafe 对照仍由严格审计拒绝，原因是标准库生成的 TZCNT。本批的 Linux musl C 入口对照只构建与审计。后续补齐了 Debug 身份对象的归属证明，并运行无 BMI Linux 客体。[默认 FreeBSD 对照](direct_other_os.md) · [Linux Debug 客体](linux_debug_direct.md)

## 复现

```sh
for opt in ReleaseSafe Debug; do
  zig build direct-c-consumer-artifact direct-c-consumer-audit \
    -Dtarget=x86_64-freebsd -Dcpu=baseline -Doptimize="$opt" \
    --prefix "zig-out/freebsd/$opt" -Daudit-python=/path/to/audit-venv/bin/python -j1
done
python3 tools/check_freebsd_direct.py --iso /path/to/FreeBSD-14.4-RELEASE-amd64-bootonly.iso \
  --release-safe zig-out/freebsd/ReleaseSafe/bin/zev-direct-consumer \
  --debug zig-out/freebsd/Debug/bin/zev-direct-consumer \
  --output /tmp/zev-freebsd-execution.json
```

从官方目录下载并解压 `bootonly.iso.xz`。执行脚本在重制前校验原始 ISO，需要 `bsdtar`、`xorriso` 和 `qemu-system-x86_64`。Linux CI 的跨目标步骤编译并审计 FreeBSD Debug 和 ReleaseSafe 产物。 [官方介质](https://download.freebsd.org/releases/amd64/amd64/ISO-IMAGES/14.4/)
