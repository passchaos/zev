# RISC-V 最终 ELF 的跳转边界

旧审计只把已有符号起点记录为跨函数边。实际链接的回归产物从基线跳到 RVV 帮助函数的第二条指令。旧版 `b272edc` 接受该产物，修复后的审计沿同一条边检查目标指令，因基线未声明 V 而拒绝。

直接跳转、条件跳转和可解析的相邻 `AUIPC`、可选 `ADDI`、`JALR` 序列按机器码计算目标，支持压缩形式及反汇编局部标签。可解析目标须对应实际解码的指令起点。普通帮助函数内部的合法边纳入闭包，跨进专用 ABI 入口内部或顺序落入专用入口会被拒绝。顺序落下参与 ISA 检查。专用代码归属依赖显式跳转与独立对象的符号、指令匹配，代码相邻本身不授予专用归属。

原版 Zig 0.16.0 交叉链接七份 ELF。基线内部跳转通过。跳入 RVV 帮助函数内部的直接与 PC 相对间接形式、跳入专用 ABI 中部、跳到指令的第二个半字、顺序落入专用 ABI、以及相邻但未归属的 RVV 代码均被拒绝。13 项按字节编码的控制流回归也通过。真实 ELF 测试由两档 RVV guest CI 的编译审计步骤执行。[链接正负例](riscv_linked_flow/fixtures.json)

两个优化等级的未裁剪 guest、无 LTO／Full／Thin LTO 裁剪 guest 和迁移 ELF 共十份按新规则复审，最终文件 SHA-256 对应先前实际启动记录。回归产物只执行链接和审计。运行时函数指针的选择和执行仍由生成 Plan 的范围检查与实际入口测试验证。[复审摘要](riscv_linked_flow/review.json) · [原始审计](riscv_linked_flow/audit_reports.json.gz)

```sh
python3 tools/test_riscv_flow.py
python3 tools/test_riscv_linked_flow.py --zig zig --objdump llvm-objdump
```
