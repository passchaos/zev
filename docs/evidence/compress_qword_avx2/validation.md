# 四通道 qword C0：正确性、机器码与完整失败归档

**这是验证证据发布，不采用生产候选，也不是性能准入。** 固定 C0 仅新增四通道 `Block.compressStore` / `Block.compress` 后端，不接入整段单遍压缩。当前生产算法不变；计时初筛另行授权、单独归档。

## 固定身份与通过范围

- 基线：`81eb469038b9cc82fdb702c283ae7b1286bd0be2`；候选仅三个文件 delta。
- C0 manifest SHA256：`09bc23786c5b2235a55cbeaa10493459b6b3a318ed86fff99b7a12d033bf4536`。
- Patch SHA256：`a36b011ea426efea3ceffe2a10eb62e154ab60f2b194e42644744d3c38b1ef96`。
- 38 个通过的 Zig 测试单元：26 个运行期实质测试、6 个 comptime、6 个导入单元；AArch64 generic **仅编译**。
- 新公共只读后缀测试 Safe/Fast 合计 19,584 次调用通过，保护目标是禁止同值写入，不只比较后缀值。
- Safe/Fast 每个对象及 ELF 各 30 个命名入口、19 个独立 body；60/60 对象至 ELF 检查通过。旧 dword/bitmap-pack 路径 34/34 字节、重定位和常量等价。
- Highway finite-predicate 与公开 `Not(Eq(...))` NaN corpus 各 105,930 calls 通过；211,860 是两组、三实现的调用合计，不是独立输入数。

128 B signed 控制表、成对 dword `VPERMD`、精确 `VPMASKMOVQ` 和整数后缀清零的对象审查通过；候选仍有分支、mask-byte 栈写，没有向量 spill。不能把这些事实直接当成吞吐收益。

## 契约与失败边界

固定真实 Highway commit pin 为 `cf2ce3b10d4e70e0f640b8c1191631f33e2d8d66`，codeload archive SHA256 为 `e12203b72e0e561bc28cc0a91a57323a94dad3a3b245d4898b9837a5a3437950`。312 个源码文件及原 upstream archive 全部附带，单个 `LICENSE` 含 Apache-2.0 / BSD-3-Clause 双许可全文。这是内容身份，不是 Git checkout 或签名认证。

Highway 浮点原生 `Ne` 是 ordered，不等于 Zig NaN `!=`；原失败、修正和单独 unordered corpus 全留。127 条 indexed commands 的 **7 条非零**、254 个 streams、单独的早期 discovery 失败，以及失败对象、中间 ELF 和修正 diff 均未删除。

早期五个 Python audit helper 未当时冻结，包内重建版只证明重建身份；不能冒充当时原件。父初稿 verifier 路径假设失败也如实说明。归档接手另保留两条打包非零：父误要求独立 LICENSE 文件；旧 worker 的防覆盖检查退出。这些不是候选正确性失败，也没有伪报为成功命令。

## 可移植证据

按[归档说明](../archives.md)恢复分卷后，目录 [validation/](validation/) 中的四个 `validation.tar.gz.part-*` 是原归档的逐字节分卷，不是删减包。`PARTS.json` 列出每卷 SHA/大小；`delivery-receipts.tar.gz` 保存封存、新解包、普通/`-O` 核验完整收据和外层元数据。

```text
reassembled archive bytes: 164148488
archive SHA256: 77b798a07e9de69e56b65a1061249c22253fd666ed2319052abd217d38afe456
MANIFEST.json SHA256: 12e2016c91d86db7796c3a1d40d09f1ab73b8427d2753ad41695777b7f80bbfa
regular files: 2245 (including MANIFEST.json); symlinks: 2
uncompressed regular bytes: 840159459
```

父侧已从该归档新解包运行只读 verifier：普通 Python 与 `-O` 均 exit 0，输出逐字节一致。清单覆盖 **2,244 regular files + 2 symlink targets**，清单自身由外部 SHA 和归档 SHA 绑定；原 **1,688/1,688** evidence 项及 3,447 次 source/artifact 引用 SHA 检查通过。外层 **47/47** delivery SHA 通过。

```sh
cat validation/validation.tar.gz.part-* > /tmp/opencode/qword-validation.tar.gz
sha256sum /tmp/opencode/qword-validation.tar.gz
mkdir /tmp/opencode/qword-validation-replay
# 在新的空目录解包；先比对上面的 archive SHA。
tar -xzf /tmp/opencode/qword-validation.tar.gz -C /tmp/opencode/qword-validation-replay
python3 -B /tmp/opencode/qword-validation-replay/zev-qword-validation/verify.py \
  --manifest-sha256 12e2016c91d86db7796c3a1d40d09f1ab73b8427d2753ad41695777b7f80bbfa
python3 -B -O /tmp/opencode/qword-validation-replay/zev-qword-validation/verify.py \
  --manifest-sha256 12e2016c91d86db7796c3a1d40d09f1ab73b8427d2753ad41695777b7f80bbfa
```

只需 Python 标准库，无网络、编译器或原临时路径。verifier 不执行 ELF、不导入历史 helper、不启动计时。它核对历史 codegen JSON，不重新反汇编或解析 ELF 重定位；原实际对象审查与父独立审查另在包内保留。

所有 non-cache 原件均包含；额外保留 181 个有引用/可能有意义的 cache 文件。排除的 2,025 个 cache 文件有完整路径、SHA、大小与理由，但包内无法再读取被排除内容，分类仍是封存声明。

**正确性及证据闭环通过，不意味着正式性能准入，也不证明超越 Highway 或业界最佳。**
