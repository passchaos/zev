const std = @import("std");
const builtin = @import("builtin");
const crc = @import("crc");
const bank = @import("bank.zig");
const config = @import("comparison_config");
pub const panic = std.debug.simple_panic;

export fn zev_native_crc_batch(previous: u32, bytes: [*]const u8, len: usize, kind: u32, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(bytes);
        result += nativeUpdate(@enumFromInt(kind), previous, bytes[0..len]);
    }
    return result;
}

inline fn nativeUpdate(kind: bank.Kind, previous: u32, bytes: []const u8) u32 {
    if (kind == .castagnoli) return nativeCastagnoli(previous, bytes);
    if (bytes.len >= crc.min_input_len) {
        if (comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul))
            return crc.ieeePclmul(previous, bytes);
        if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes))
            return crc.ieeePmull(previous, bytes);
    }
    return crc.ieee(previous, bytes);
}

inline fn vortUpdate(kind: bank.Kind, previous: u32, bytes: []const u8) u32 {
    if (comptime !config.has_vort) unreachable;
    const checksum = @import("vort_checksum");
    if (kind == .ieee) return checksum.crc32UpdateBest(previous, bytes);
    var state: checksum.Crc32C = .{ .value = ~previous };
    state.update(bytes);
    return state.digest();
}

export fn zev_vort_crc_batch(previous: u32, bytes: [*]const u8, len: usize, kind: bank.Kind, iterations: usize) usize {
    var result: usize = 0;
    for (0..iterations) |_| {
        std.mem.doNotOptimizeAway(bytes);
        result +%= vortUpdate(kind, previous, bytes[0..len]);
    }
    return result;
}

export fn zev_native_crc_trace(groups: [*]const bank.Group, count: usize, kind: bank.Kind, iterations: usize, vort: bool) usize {
    if (vort) return trace(groups[0..count], kind, iterations, true);
    return trace(groups[0..count], kind, iterations, false);
}

export fn zev_native_crc_verify(groups: [*]const bank.Group, count: usize, kind: bank.Kind, vort: bool) bool {
    for (groups[0..count]) |group| {
        var state: u32 = 0;
        for (group.chunks[0..group.count]) |chunk| {
            const bytes = chunk.ptr[0..chunk.len];
            state = if (vort) vortUpdate(kind, state, bytes) else nativeUpdate(kind, state, bytes);
            if (state != chunk.expected) return false;
        }
    }
    return true;
}

inline fn trace(groups: []const bank.Group, kind: bank.Kind, iterations: usize, comptime vort: bool) usize {
    var result: usize = 0;
    for (0..iterations) |_| for (groups) |group| {
        var state: u32 = 0;
        for (group.chunks[0..group.count]) |chunk| {
            std.mem.doNotOptimizeAway(chunk.ptr);
            state = if (vort) vortUpdate(kind, state, chunk.ptr[0..chunk.len]) else nativeUpdate(kind, state, chunk.ptr[0..chunk.len]);
        }
        result +%= state;
    };
    return result;
}

inline fn nativeCastagnoli(previous: u32, bytes: []const u8) u32 {
    if (comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .pclmul)) {
        if (bytes.len >= crc.min_input_len) return crc.castagnoliPclmul(previous, bytes);
    } else if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .aes)) {
        if (bytes.len >= crc.min_input_len) return crc.castagnoliPmull(previous, bytes);
    }
    return if (comptime builtin.cpu.arch == .x86_64 and std.Target.x86.featureSetHas(builtin.cpu.features, .sse4_2))
        crc.castagnoliSse42(previous, bytes)
    else if (comptime builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .crc))
        crc.castagnoliArm(previous, bytes)
    else
        crc.castagnoli(previous, bytes);
}
