pub const model = @import("model.zig");
pub const selector = @import("selector.zig");
pub const probe = @import("probe.zig");
pub const diagnostic = @import("diagnostic.zig");
pub fn features(indices: []const u16) model.Features {
    var result: model.Features = .empty;
    for (indices) |index| result.addFeature(@intCast(index));
    return result;
}
