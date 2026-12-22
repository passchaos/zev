# 独立静态嵌入的强所有权符号

3da7d18 把组身份导出移到独立数据对象后，Windows 完整 CI 的静态 namespace 负例失败。数据对象作为静态库成员按需提取：两个独立根对象都引用同一个身份符号时，链接器只需提取一份数据定义，因而相同 namespace 的两份库不再必然产生重复定义。Windows 交叉链接复现为 16/16 步骤成功，违背设计 §4.3/§7.1。

生成模块现在在每个嵌入编译单元中定义强 `zev_instance_abi1_<namespace identity>` 函数，返回该组真实身份数据的地址。它与独立身份数据对象分别承担所有权和数据职责；普通热调用不读取或调用该函数，没有新增调度全局状态或启动逻辑。同一个编译单元内的重复注册继续复用模块。

Windows x86_64-msvc 交叉链接现对重复 namespace 明确报 duplicate symbol，列出两个库根对象；两个不同 namespace 的静态库为 23/23 编译/链接步骤通过。本机真实静态消费者、重复 namespace 负例和热路径/最终 ISA 检查通过。原始 CI 注释、前后结果和源码摘要见 [validation.json](static_ownership/validation.json)。3b5a250 的 Windows 完整任务及 `Static kernel library instances` 正负例已实际通过，Linux 完整任务也通过；macOS 因托管 Runner 未取得而取消，不能计为全平台 CI 通过，见 [ci.json](probe_failure/ci.json)。
