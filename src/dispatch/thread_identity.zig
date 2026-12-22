const std = @import("std");
const builtin = @import("builtin");

// Assigned only during cold initialization. IDs are never reused, including
// when an OS thread id or a TLS allocation is reused by a later thread.
var next_identity = std.atomic.Value(u64).init(1);
threadlocal var identity: u64 = 0;
threadlocal var native_id: std.Thread.Id = 0;

pub const Key = struct {
    id: u64,
    native: std.Thread.Id,

    pub inline fn isCurrent(self: Key) bool {
        return self.id != 0 and currentIdentity() == self.id;
    }

    pub inline fn check(self: Key) error{WrongThread}!void {
        if (!self.isCurrent()) return error.WrongThread;
    }

    pub inline fn assertCurrent(self: Key) void {
        if (!self.isCurrent()) @panic("zev thread plan used by a different thread");
    }

    // Native identity is checked only at cold binding boundaries. Hot calls
    // read the already initialized TLS identity and perform no syscall/atomic.
    pub fn checkCold(self: Key) error{WrongThread}!void {
        try self.check();
        if (self.native != currentNativeId()) return error.WrongThread;
    }
};

fn claimIdentity() u64 {
    var next = next_identity.load(.monotonic);
    while (next != std.math.maxInt(u64)) {
        if (next_identity.cmpxchgWeak(next, next + 1, .monotonic, .monotonic)) |changed| {
            next = changed;
        } else return next;
    }
    @panic("zev thread identity capacity exhausted");
}

// A caller can suspend on one native thread and resume on another. Keep the
// TLS address calculation out of that caller's frame. In particular LLVM can
// otherwise retain AArch64's TPIDR_EL0 across an opaque I/O call.
pub noinline fn capture() Key {
    const current = currentNativeId();
    if (identity == 0 or native_id != current) {
        identity = claimIdentity();
        native_id = current;
    }
    return .{ .id = identity, .native = native_id };
}

noinline fn currentIdentity() u64 {
    // The load must occur on every call, including calls before and after
    // suspension in the same function. It has no syscall or atomic traffic.
    const current: *const volatile u64 = &identity;
    return current.*;
}

fn currentNativeId() std.Thread.Id {
    // Zig 0.16 caches Linux's TID in TLS, which a fork child inherits. Cold
    // binding must consult the kernel; hot checks still read only our TLS key.
    if (comptime builtin.os.tag == .linux) return @bitCast(std.os.linux.gettid());
    return std.Thread.getCurrentId();
}
