const old = @import("old");
const candidate = @import("candidate");

export fn zev_old(ptr: [*]const u64, len: usize) u64 {
    return old.sumTreeAs(u64, u64, ptr[0..len], .wrapping);
}
export fn zev_new(ptr: [*]const u64, len: usize) u64 {
    return candidate.sumTreeAs(u64, u64, ptr[0..len], .wrapping);
}
