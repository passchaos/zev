const builtin = @import("builtin");
const z = @import("zev");
const options = @import("negative_options");
export fn rejected() u32 {
    if (comptime builtin.cpu.arch == .x86_64) {
        return if (comptime options.byte) z.intrinsics.x86.crc32CByte(0, 1) else z.intrinsics.x86.crc32CWord(0, 1);
    }
    return if (comptime options.byte) z.intrinsics.aarch64.crc32CByte(0, 1) else z.intrinsics.aarch64.crc32CWord(0, 1);
}
