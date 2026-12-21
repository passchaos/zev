const builtin = @import("builtin");
const z = @import("zev");
pub const features = builtin.cpu.features;
pub const width = z.Block(u8, .native).N;
