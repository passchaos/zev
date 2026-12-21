const text = @import("text");
export fn force() usize {
    return text.direct.countStarts(&.{});
}
