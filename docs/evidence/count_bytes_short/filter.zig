const zev = @import("zev");

fn keep(comptime D: type, value: D.V) D.Mask {
    return D.ne(value, D.splat(' ')).andWith(D.gt(value -% D.splat(9), D.splat(4)));
}

export fn filter_bytes(src: [*]const u8, len: usize, dst: [*]u8, capacity: usize, consumed: *usize) usize {
    const result = zev.filterInto(u8, src[0..len], dst[0..capacity], keep);
    consumed.* = result.consumed;
    return result.written;
}
