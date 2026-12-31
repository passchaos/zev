# 实验归档

`zev-experiment-archives-2026-12-31.tar` 保存了历史清理前 `4713c7d8419acb5ec98be92a52327f85a0931db8` 的大型实验包。归档由仓库维护者提供。原始仓库路径及对应 SHA-256 见[校验清单](archives.sha256)。

归档包 SHA-256 为 `e07a98efa925a881b8a8702aa36e2447833f9407a80ac0fd6a5c2859f78842c3`。从仓库根目录恢复并验证全部文件。

```sh
tar -xf /path/to/zev-experiment-archives-2026-12-31.tar
shasum -a 256 -c docs/evidence/archives.sha256
```

也可以在 `tar -xf` 命令末尾指定清单中的单个路径，然后按报告中的命令复验。更早版本的归档可从清理前的 Git 镜像恢复。
