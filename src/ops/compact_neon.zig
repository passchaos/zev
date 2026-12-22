const std = @import("std");
const builtin = @import("builtin");
const neon = @import("../intrinsics/aarch64.zig");
const compact_bytes = @import("compact_bytes.zig");

const ByteVector = @Vector(16, u8);

pub fn supported(comptime T: type, comptime lanes: usize) bool {
    return lanes == 16 and (T == u8 or T == i8) and builtin.cpu.arch == .aarch64 and builtin.cpu.arch.endian() == .little and
        builtin.zig_backend == .stage2_llvm and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
}

pub inline fn store(comptime T: type, dst: []T, selected: @Vector(16, bool), values: @Vector(16, T)) usize {
    const bytes: ByteVector = @select(u8, selected, @as(ByteVector, @splat(255)), @as(ByteVector, @splat(0)));
    // A nibble per lane suffices to reject the two uniform masks.
    const nibbles: @Vector(8, u8) = asm ("shrn %[out].8b, %[input].8h, #4"
        : [out] "=w" (-> @Vector(8, u8)),
        : [input] "w" (@as(@Vector(8, u16), @bitCast(bytes))),
    );
    const mask: u64 = @bitCast(nibbles);
    if (mask == std.math.maxInt(u64)) {
        dst[0..16].* = values;
        return 16;
    }
    if (mask == 0) return 0;
    return storePartial(T, dst, bitsFromMask(selected), values);
}

inline fn storePartial(comptime T: type, dst: []T, bits: u16, values: @Vector(16, T)) usize {
    const low: u8 = @truncate(bits);
    const high: u8 = @truncate(bits >> 8);
    const indices: ByteVector = @bitCast([2]u64{ compact_bytes.permutations[low], compact_bytes.permutations[high] | 0x0808080808080808 });
    const compacted: [2]u64 = @bitCast(neon.tableLookup(@bitCast(values), indices));
    const lo_count: usize = compact_bytes.counts[low];
    const hi_count: usize = compact_bytes.counts[high];
    compact_bytes.storeHalf(std.mem.sliceAsBytes(dst[0..lo_count]), compacted[0]);
    compact_bytes.storeHalf(std.mem.sliceAsBytes(dst[lo_count..][0..hi_count]), compacted[1]);
    return lo_count + hi_count;
}

inline fn bitsFromMask(selected: @Vector(16, bool)) u16 {
    const weights: ByteVector = .{ 1, 2, 4, 8, 16, 32, 64, 128, 1, 2, 4, 8, 16, 32, 64, 128 };
    const masked = @select(u8, selected, weights, @as(ByteVector, @splat(0)));
    const halves: @Vector(8, u16) = asm ("addp %[pair].16b, %[input].16b, %[input].16b\n" ++
            "addp %[pair].16b, %[pair].16b, %[pair].16b\n" ++
            "addp %[pair].16b, %[pair].16b, %[pair].16b"
        : [pair] "=w" (-> @Vector(8, u16)),
        : [input] "w" (masked),
    );
    return halves[0];
}
