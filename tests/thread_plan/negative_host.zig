const scoped = @import("scoped");
const shared = @import("shared");
const options = @import("negative_options");

pub fn main() void {
    invalid();
}

export fn invalid() void {
    if (comptime options.operation == 0) {
        const host: shared.Host = undefined;
        _ = scoped.resolveWith(host, .{}) catch return;
    } else {
        const host: scoped.Host = undefined;
        _ = shared.resolveWith(host, .{}) catch return;
    }
}
