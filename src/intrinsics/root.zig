//! Direct ISA instructions. Admission checks the compiled object target.
//! Runtime deployment must additionally use a plan backed by real CPU detection.
pub const x86 = @import("x86.zig");
pub const aarch64 = @import("aarch64.zig");
pub const sve = @import("sve.zig");
pub const rvv = @import("rvv.zig");
