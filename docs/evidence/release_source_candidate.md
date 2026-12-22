# 同一候选归档的三平台消费

工作流从提交树生成 `zev.tar.gz` 和候选清单。三平台下载同一份压缩文件。消费测试将其通过本地 HTTP 提供给原版 Zig，使用独立项目与缓存，通过 URL 和 Zig 包哈希解析。native、baseline、withdrawn 各验证 8,320 组输入，业务源码在撤销前后保持同一摘要。

发布汇总要求收据绑定候选归档 SHA-256、文件大小、Zig 包哈希和业务源码摘要。汇总和最终发布检查均核对解压后的 tar 与同提交的 Git 归档。旧工作流的收据格式仍可用于历史审阅，当前门禁需要包含候选包证据的收据。

`609c6b8` 的运行上传了三份原生收据，汇总在业务源码摘要处正确拒绝。归档和包哈希已通过汇总校验。生成独立项目时的文本模式写入在 Windows 会把 LF 转为 CRLF，因此生成文件现在用 UTF-8 字节写入。三平台在消费前均执行相同的字节断言。[失败汇总](https://github.com/passchaos/zev/actions/runs/51061995719/job/157674397970)

本机 macOS 用 `008161a` 的候选归档完成三种消费配置，baseline 实际选中 `arm_i8mm`，撤销后回到 direct。11 项发布验证测试通过，覆盖篡改归档、更换清单与收据、缺少或不一致的原生报告，以及运行身份不匹配。工作流通过 actionlint 检查。[本机候选与签名记录](release_source_candidate/macos.json)

签名检查使用无远端的临时仓库和临时 SSH 密钥演练。标签带可信签名且指向 HEAD 时通过，缺失、未签名、不受信任以及指向其他提交时拒绝。正式标签 CI 使用仓库配置的 OpenPGP 公钥。三平台消费和正式标签步骤的远端验证以实际运行收据为准。

```sh
python3 tools/release_source.py --output zig-out/release-source
python3 tools/check_archive_package.py --zig zig --repo . \
  --candidate zig-out/release-source --output zig-out/archive-package.json
python3 tools/test_release_evidence.py
```
