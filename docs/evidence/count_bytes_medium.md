# AVX2 中等长度字节计数

公共 `countIf(u8/i8)` 在 129–256 字节先统计前四个向量中不满足谓词的字节。余下一个字节时直接求值。余下 2–128 字节时，按需再处理两个完整向量，将末 64 个字节的两个掩码拼成一个 `u64`，移出已计入的字节，执行一次 `POPCNT`。在非 UTF-8 续字节谓词的实际 ELF 中，前四组比较都直接读取内存。129 字节的最后一项由单字节比较完成。

257–1023 字节把完整向量分给四条累加链，留出 1–32 字节由最后一个界内向量覆盖。384 字节起先计数未对齐的前缀，将主体的每次加载对齐到 32 字节。最多 31 个完整向量，即使每个元素都未命中，四条链合并后单个字节 lane 也最多为 31。一次 `VPSADBW` 就能扩宽归约。在自然偏移 38 的 1023 字节输入上，这对应 26 字节前缀、31 个对齐向量和 5 字节尾部。 [实测 ELF 的新旧内核及 Highway 指令](count_bytes_medium/kernels.asm.gz)

## 计时口径

i9-13900K，固定 P 核 CPU 6 或 CPU 8，Zig 0.16.0 LLVM ReleaseFast x86-64-v3。旧 Zev 是 `8375a4e5987e190398b11bf9869181c8df00be33`。每份 ELF 都编入指向同一旧函数的两个 A/A 标签、一个新函数、Highway `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66` 的 AVX2 掩码计数与字节累加两个实现。GCC 13.3 和 Clang 21 分别用于编译 Highway。按每个条件的逐进程中位数再取中位数，选当行最快的 Highway。表中倍数均为同轮对照用时除以候选用时，1 以上表示候选更快。

自然布局有 148 个条件，覆盖整个短输入段、中等长度的全部 32 字节边界及附近长度、长输入和冻结文档。每个进程 20 轮，CPU 6 使用 5 个进程，CPU 8 使用 3 个。另在 CPU 6 对 30 个条件分别固定首行地址模 64 为 0、1、38、63，各用 3 个进程。训练及验证的中段子集按原顺序截取长度 129–1023 字节的自然行，共 110 行 / 33,171 字节和 33 行 / 8,948 字节。这些子集用于选择候选。

| 自然布局 | 相对旧 Zev | 相对最快 Highway |
|---|---:|---:|
| 129 字节 | 1.182–1.204× | 1.278–1.552× |
| 1023 字节 | 1.381–1.387× | 1.202–1.337× |
| 83 个中段固定长度等权几何平均 | 1.189–1.195× | 1.266–1.424× |
| 两份文档中 129–1023 字节的行 | 1.005–1.029× | 1.385–1.472× |
| 两份完整文档 | 1.004–1.030× | 1.573–1.751× |
| 两份文档中 0–31 字节的控制行 | 0.988–1.025× | 1.652–1.706× |

Clang CPU 6 的 1023 字节中位耗时为旧 Zev 9.74 ns、新 Zev 7.00 ns、最快 Highway 8.45 ns。83 个长度在四个编译器与核心组合中的最低 Highway 配对中位数是 1.034×。部署时仍需考虑输入长度和对齐。257、288 和 384 字节在四个组合上均比旧 Zev 慢，另有 Clang CPU 6 的 768 字节为 0.928×，95% 配对区间为 0.920–0.971。对齐到 64 字节时，384 字节只有旧版的 0.878–0.880×。同一组显式偏移中，1023 字节相对旧版的范围为 1.002–1.476×。 [逐条件中位数、区间与对照](count_bytes_medium/results.json.gz)

另用 Clang 将候选和更早的 Zev `cfe383e25547e68acfaa18664391ce5ae7c3cef1` 编进同一 ELF，直接检查上轮退化的 129 字节。在 CPU 6 和 CPU 8 上分别为 1.201×（95% 区间 1.200–1.210）和 1.250×（1.231–1.272）。每个核心使用 5 个进程，每进程 20 轮。 [早期基线原始样本](archives.md) (`count_bytes_medium/additional-samples.tar.gz`)

## 独立文档留出

固定候选源码 SHA-256 `65887f2fa3ae524b15c343f395df0b7756bbe4a5783a370e3704f2740ddc709f` 后首次计时。银行包含 ICUZ、Zig、Highway、wgpu 的 1,214 条完整原始文档行，保留换行和行序，共 239,905 字节。实际行长为 129–766 字节，1,022 行在 129–256 字节范围内。24 行含非 ASCII 字节。独立标量共得到 239,829 个非续字节。银行和既有训练、验证、显示名及 ICUZ README 语料之间的逐字节交集为空。每个 ELF、每个核使用 5 个进程，每进程 20 轮。

| 对照编译器、核心 | 相对旧 Zev | 95% 配对区间 | 相对最快 Highway | A/A |
|---|---:|---:|---:|---:|
| GCC，CPU 6 | 1.132× | 1.109–1.145 | 1.463× | 1.023× |
| GCC，CPU 8 | 1.112× | 1.084–1.131 | 1.470× | 1.008× |
| Clang，CPU 6 | 1.081× | 1.059–1.109 | 1.514× | 1.011× |
| Clang，CPU 8 | 1.103× | 1.085–1.118 | 1.488× | 1.022× |

在四次留出测量中，A/A 配对中位数偏离 1 的幅度最高为 2.33%。每次 A/B 的 95% 配对区间下限均高于 1.05。语料以 ASCII 开发文档为主。

## ICUZ 公开计数和排序

隔离构建固定 ICUZ `09300211036cb174a192e0ce7e43d24d5798b67a` 和 Regexz `21755cadc3a8ec4fa24c6a122796e52af5104cca`。五个受控输入重复同一段混合 UTF-8 文本，到指定长度以 ASCII 补齐。三臂、两档优化的完整排序键和排序元素输出各 15,528,464 字节，逐字节相同，也保留了上轮 15,152,560 字节的完整前缀。ReleaseSafe 各臂的选定实现命中 10,330 次，处理 3,414,189 字节，计出 2,230,079 个标量。另一实现的三个计数器均为零。ReleaseFast 移除审计计数器。 [路由、完整输出摘要与首轮配对区间](count_bytes_medium/icuz-summary.json)

每个长度、公开入口和核心各跑 24 轮，轮换旧版 A、旧版 B 和候选的执行次序，共 2,160 次计时。表内每格依次是 CPU 6 和 CPU 8 的配对中位数。

| 字节 | 公开计数 | 完整排序键 | 完整排序元素 | 公开计数复测 |
|---:|---:|---:|---:|---:|
| 129 | 1.217 / 1.167× | 1.004 / 1.029× | 0.991 / 1.002× | 1.203 / 1.203× |
| 511 | 1.180 / 0.942× | 1.016 / 1.004× | 1.002 / 0.998× | 1.180 / 1.180× |
| 512 | 1.037 / 0.836× | 1.009 / 0.996× | 1.013 / 0.971× | 1.039 / 1.037× |
| 513 | 1.135 / 0.766× | 0.989 / 1.008× | 1.000 / 1.018× | 1.134 / 1.141× |
| 1023 | 1.314 / 1.129× | 0.999 / 1.002× | 1.005 / 0.986× | 1.287 / 1.314× |

511–513 字节在 CPU 8 的首轮计数中慢于旧版，其中 513 字节为 0.766×，95% 区间为 0.745–0.840。对同一 ELF 的五个计数条件均增加独立 48 轮，交换核心及长度的执行顺序。CPU 8 的三行分别为 1.180×、1.037×、1.141×。首测与复测的方向相反，原因尚未隔离。每个长度的完整排序元素 A/B 区间均跨过 1。511 字节的 CPU 6 排序键为 1.016×，该长度走栈路径，路由审计确认这里调用计数的次数为零。 [首轮原始样本、消费补丁与完整输出](archives.md) (`count_bytes_medium/icuz-evidence.tar.gz`) · [第二轮独立计数样本](archives.md) (`count_bytes_medium/additional-samples.tar.gz`)

## 正确性与重跑

`u8`、`i8` 两种类型各检查起始偏移 0–31、长度 129–1024 的所有组合，57,344 个切片逐一与独立标量前缀计数比较。另在两侧保护页上覆盖全命中、全未命中、混合谓词及计数器扩宽边界。x86-64-v3 LLVM Debug 和 ReleaseSafe 在本机与 QEMU 均通过。基线 x86 本机、基线 AArch64 QEMU 的 ReleaseSafe 回退通过。Windows 和 macOS 的 x86-64-v3 消费对象在本机完成交叉编译。 [测试记录](count_bytes_medium/guard-tests.txt) · [跨平台对象](count_bytes_medium/cross-build.txt)

从本提交的 Zev 根目录运行，`out` 为新建的临时目录。微基准归档包含两套编译的构建清单、测量源码、原始计时、文档银行、来源、标量预期、留出生成器及两核重跑命令。离线复算覆盖 310,800 条计时和 3,404 条工作器元数据，逐项核对顺序、计数、每进程和合并中位数、配对区间及最快 Highway 的选择。

```sh
evidence="$PWD/docs/evidence/count_bytes_medium"
out="$(mktemp -d)"
(cd "$evidence" && sha256sum -c micro.sha256)
python3 -B "$evidence/replay-micro.py" "$evidence/micro.tar.gz"
python3 -B "$evidence/replay-micro.py" "$evidence/micro.tar.gz" --print-rerun
mkdir "$out/icuz"
tar -xzf "$evidence/icuz-evidence.tar.gz" -C "$out/icuz"
python3 -B "$out/icuz/pack-icuz.py" --recompute "$out/icuz"
```

ICUZ 归档中的 `REPLAY.md` 和 `restore.sh` 提供基于三个固定 Git 仓库的完整重建方法。重建后可用 `row.py --elf ReleaseFast/bin/icuz-count --cpu 8 --rounds 48 --case heap-513 --op count --output <新目录>` 复测上表中的一个条件。复现早期基线的 129 字节对照，可用以下命令。将核心换为 8 可重跑第二行。

```sh
python3 -B tools/benchmark_count_bytes.py --baseline-ref cfe383e --cxx clang++-21 \
    --highway /path/to/highway --build-only --output "$out/early"
python3 -B tools/benchmark_count_bytes.py --exe "$out/early/count-bytes" \
    --cpu 6 --rounds 20 --processes 5 --case 129 --output "$out/early-cpu6"
zig test -fllvm -lc -OReleaseSafe -target x86_64-linux-musl -mcpu=x86_64_v3 \
    --test-filter countIf --dep zev -Mroot=tests/guard_pages.zig \
    -OReleaseSafe -target x86_64-linux-musl -mcpu=x86_64_v3 -Mzev=src/root.zig
```
