# 从 jxl_simd 借鉴通用 SIMD 逻辑

参考本机 `~/Work/jxl-rs/jxl_simd`，源码版本为 `183b96192edcc6ae24903252da94398b5c9f9233`。这是一份源码分析，不是吞吐对照或接口兼容目标。Zev 的定位仍是可移植 SIMD 核心、普通 Zig 内核和函数多版本构建；按真实调用方收益扩展原语。

## 优先借鉴的机制

| 机制 | jxl-rs 的实际使用 | 对 Zev 的启发 |
|---|---|---|
| 数据布局与访存融合 | `jxl/src/render/channels.rs` 的 2/4/8 路交错写入，`jxl_simd` 的交错 load/store 与反交错 load | 可抽出通用的多路交错/反交错原语，服务图像、音频和线性代数。与 Full/Tail 的精确有效长度结合，避免中间缓冲和额外遍历。完整块/尾部各自定义访存、输出容量及重叠契约。 |
| 小块转置网络复用 | `x86_64/avx.rs` 的 8×8 shuffle 网络同时用于 transpose 与 8 路交错；`jxl_transforms` 多个 DCT 实现调用 transpose_square | 借鉴可复用的固定小块重排网络和寄存器压力控制。优先用现有 interleave、shuffle 组合，验证布局后再做专用替换；DCT 本身属于消费方。 |
| ISA 与逻辑宽度分开 | Descriptor256/128 与 maybe_downgrade；更高 ISA 上仍可用较窄向量 | Zev 已有 fixed/cap 描述符，可在同一专用对象中保留 CPU 特性并缩小 lane 数。参考点是按算法与寄存器成本选宽度，再做完整 Plan 校准，而非把更宽当成更快。 |
| 按调用方准备小查表 | `render/stages/noise.rs` 先准备 8 项表，再做多次查表和插值 | 借鉴准备与查询分离、复用准备成本，以及按精度预算选择查表方式。明确分开精确 f32 与 BF16 近似语义；需要更高效的通用浮点查表时以真实调用方和最终指令验证驱动。 |
| 存储格式与计算类型分开 | `render/stages/convert.rs` 读取 f16 位模式，`low_memory_pipeline/save/identity.rs` 将 f32 写成 f16 位模式 | 可按需要补 f16 位模式转换与批量 pack/store，保持计算侧 f32 和普通 u16/f32 切片 ABI。单项格式转换需求不意味着要扩大整个 Block 算术类型体系。 |

## 应由 Zev 明确的数值规则

源码中，同名操作并不总有跨后端相同的精度：scalar 的 mul_add 是普通乘加，SSE 与未启用 relaxed-simd 的 Wasm 路径也分开乘加；AVX/FMA 与 NEON 可融合。Zev 已明确区分普通运算与 fusedMulAdd，借鉴时继续保持这一界线，不能以是否存在硬件指令改变同一入口的舍入次数。

BF16 查表尤其需要单独判断：NEON 将 f32 表的高 16 位打包，丢掉低位；scalar 与 AVX2 保留完整 f32，AVX2 用 VPERMPS 精确查表。Zev 应明确命名精确/近似路径及误差契约，避免让后端选择隐式改变精度。近似实现仍需与消费方指定的误差预算和冻结负载复验对应。

round_store 的取偶数舍入、窄化与饱和可融合，但应沿用 Zev 已定义的 NaN、无穷、边界和舍入规则；x86 的当前 MXCSR 舍入模式不应悄悄替代显式契约。整数最小负数 abs 的回绕/饱和，以及浮点 min/max 的 NaN/符号零规则也应分别命名或核对。

NEON f16 转换路径的另一条经验是按实际指令授权：源代码用 FCVTL/FCVTN，不能仅因处理 f16 就把完整 FP16 算术特性作为必需条件。精确 ISA 需求仍由解析后的特性、独立对象和最终审计证明。

## 在 Zev 中的落点

通用布局、重排和格式转换适合原语层；具体融合顺序、DCT、颜色和噪声管线属于普通业务内核。多版本继续通过 addKernels、独立对象、真实 probe 与具名 Plan 提供，不复制 Rust 的 Descriptor/Vec trait 或 target_feature 包装体系。

验证可借鉴逐后端的标量参考和真实消费测试，并继续使用 Zev 的尾部/保护页、显式数值边界、实际入口计数、最终 ISA 和冻结性能准入。下一批原语选择应优先考虑通用布局与小块重排，再按明确调用方补转换和查表；不以补齐 jxl_simd 的方法清单衡量完成度。
