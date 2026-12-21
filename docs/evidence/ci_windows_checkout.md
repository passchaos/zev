# Windows 文本编码和冻结字节检出

CI [50907509707](https://github.com/passchaos/zev/actions/runs/50907509707) 的 Linux 全任务通过，Windows 停在 stock Zig 附录源文件检查。Python 默认 cp1252 无法解码 UTF-8 的 design.md，抛出 `UnicodeDecodeError`；该次运行未进入后面的 Huffman 诊断步骤。原始注释和修正前后字节摘要见 [ci_windows_checkout.json](ci_windows_checkout.json)。

附录检查现在明确按 UTF-8 读取设计和三个源文件。CI 设置 `PYTHONUTF8=1`，报告器明确按 UTF-8 解码子进程并输出，避免错误注释再次被本机代码页阻断。关闭 Python UTF-8 模式、使用 ASCII locale/cp1252 输出环境时，附录逐字检查和包含中文的子进程输出仍通过。

另一个独立问题是 Git 的文本转换：四个 `.input.bin` 虽是冻结字节，内容没有 NUL，会被 Windows `core.autocrlf=true` 视为文本。原本每份 65,536 字节的输入分别变为 design 66,289、core 67,002、ops 67,122、decoder 66,868 字节。压缩 frame 仍是原来的 65,536 字节输出；要求解码器填满扩大的切片会返回 `EndOfStream`。原版 Zig 本机复现确认 design 转换后失败、规范字节整帧匹配。此前 Windows Huffman 的具体失败阶段仍未取得，不能把这一复现写成旧 CI 的直接观测。

新增 `.gitattributes` 将二进制语料排除文本转换，并将源码/文本统一为 LF。`check_corpus_checkout.py` 同时核对当前工作区和 Windows Git 过滤结果；全部 16 个 corpus 成员的长度和 SHA-256 与 manifest 一致。CI 在单元测试之前执行此检查，让冻结字节损坏直接报告具体文件。

本机 `test-proof test-proof-cross test-huffman` 的针对性验证通过，Huffman 算法和规范 corpus 没有改动。修正提交 30df6e4 的 [CI 50912314393](https://github.com/passchaos/zev/actions/runs/50912314393) 已确认 Windows/macOS 全任务通过，包含冻结检出、附录与真实 Huffman。Linux 同样通过这三项，剩余失败发生在 QEMU 目标执行，不能将该次运行写为三平台全绿。逐步骤证据见 [ci_windows_checkout_success.json](ci_windows_checkout_success.json)。
