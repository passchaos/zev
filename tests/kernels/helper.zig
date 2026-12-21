const builtin = @import("builtin");
const z = @import("zev");
const leaf = @import("feature_leaf");
comptime {
    if (!leaf.features.eql(builtin.cpu.features) or leaf.optimize != builtin.mode)
        @compileError("transitive kernel dependency was compiled for another target or optimization mode");
}
pub const features = builtin.cpu.features;
pub const width = z.Block(u8, .native).N;
