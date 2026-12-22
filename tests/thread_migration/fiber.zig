const std = @import("std");
const builtin = @import("builtin");
const Fiber = std.Io.fiber;

// A deterministic two-thread scheduler for a single test fiber. Only the I/O
// hook changes; every file operation still uses the original real I/O backend.
pub const Mover = struct {
    stack: []align(16) u8 = undefined,
    fiber: Fiber.Context = undefined,
    origin: Fiber.Context = undefined,
    destination: Fiber.Context = undefined,
    go: std.atomic.Value(u8) = .init(0),
    base_io: std.Io,
    table: std.Io.VTable = undefined,
    context: *anyopaque,
    initialize_worker: *const fn (*Mover) void,
    body: *const fn (*Mover) anyerror!void,
    source_native: std.Thread.Id = 0,
    destination_native: std.Thread.Id = 0,
    moved: bool = false,
    work_error: ?anyerror = null,

    pub fn run(self: *Mover) !void {
        self.stack = try std.heap.page_allocator.alignedAlloc(u8, .fromByteUnits(16), 128 * 1024);
        defer std.heap.page_allocator.free(self.stack);
        self.source_native = nativeId();
        self.table = self.base_io.vtable.*;
        if (builtin.os.tag == .linux) self.table.dirOpenFile = openHook else self.table.checkCancel = cancelHook;
        const top = @intFromPtr(self.stack[self.stack.len..].ptr);
        self.fiber = switch (builtin.cpu.arch) {
            .aarch64 => .{ .sp = top, .fp = @intFromPtr(self), .pc = @intFromPtr(&entry) },
            .x86_64 => .{ .rsp = top - 8, .rbp = @intFromPtr(self), .rip = @intFromPtr(&entry) },
            .riscv64 => .{ .sp = top, .fp = @intFromPtr(self), .pc = @intFromPtr(&entry) },
            else => @compileError("migration fixture requires x86-64, AArch64 or RISC-V 64"),
        };
        active = self;
        defer active = null;
        const worker = try std.Thread.spawn(.{}, workerMain, .{self});
        const start: Fiber.Switch = .{ .old = &self.origin, .new = &self.fiber };
        _ = switchContext(0, &start);
        // The worker cannot resume the fiber until its saved context is complete.
        self.go.store(if (self.moved) 1 else 2, .release);
        worker.join();
        if (self.work_error) |err| return err;
        if (!self.moved or self.source_native == self.destination_native) return error.MigrationNotObserved;
    }

    pub fn io(self: *Mover) std.Io {
        return .{ .userdata = self.base_io.userdata, .vtable = &self.table };
    }

    fn park(self: *Mover) void {
        if (self.moved) return;
        self.moved = true;
        const suspended: Fiber.Switch = .{ .old = &self.fiber, .new = &self.origin };
        _ = switchContext(0, &suspended);
        if (nativeId() != self.destination_native) @panic("migration fixture resumed on wrong thread");
    }

    fn workerMain(self: *Mover) void {
        self.destination_native = nativeId();
        self.initialize_worker(self);
        var ready = self.go.load(.acquire);
        while (ready == 0) : (ready = self.go.load(.acquire)) std.Thread.yield() catch {};
        if (ready != 1) return;
        const resumed: Fiber.Switch = .{ .old = &self.destination, .new = &self.fiber };
        _ = switchContext(0, &resumed);
    }

    fn entry() callconv(.naked) void {
        // Use the standard Io.Dispatch trampoline convention: context FP holds
        // the object, and the switch message is already in the second C argument.
        switch (builtin.cpu.arch) {
            .aarch64 => asm volatile (
                \\mov x0, fp
                \\mov fp, #0
                \\b %[start]
                :
                : [start] "X" (&execute),
            ),
            .x86_64 => asm volatile (
                \\movq %%rbp, %%rdi
                \\xor %%ebp, %%ebp
                \\jmp %[start:P]
                :
                : [start] "X" (&execute),
            ),
            .riscv64 => asm volatile (
                \\mv a0, fp
                \\mv fp, zero
                \\tail %[start]@plt
                :
                : [start] "X" (&execute),
            ),
            else => unreachable,
        }
    }

    fn execute(self: *Mover, _: *const Fiber.Switch) callconv(.c) noreturn {
        self.body(self) catch |err| {
            self.work_error = err;
        };
        const finished: Fiber.Switch = .{ .old = &self.fiber, .new = if (self.moved) &self.destination else &self.origin };
        _ = switchContext(0, &finished);
        unreachable;
    }
};

var active: ?*Mover = null;

// The standard switch receives its message in x1/rsi/a1. A stable, exported C
// ABI keeps it in the second argument register and gives the inline assembly a
// dedicated frame that saves the caller's registers on the suspended stack.
noinline fn switchContext(_: usize, message: *const Fiber.Switch) callconv(.c) *const Fiber.Switch {
    return Fiber.contextSwitch(message);
}

comptime {
    @export(&switchContext, .{ .name = "zev_test_context_switch" });
}

fn openHook(userdata: ?*anyopaque, dir: std.Io.Dir, path: []const u8, options: std.Io.Dir.OpenFileOptions) std.Io.File.OpenError!std.Io.File {
    const self = active.?;
    self.park();
    return self.base_io.vtable.dirOpenFile(userdata, dir, path, options);
}

fn cancelHook(userdata: ?*anyopaque) std.Io.Cancelable!void {
    const self = active.?;
    self.park();
    return self.base_io.vtable.checkCancel(userdata);
}

fn nativeId() std.Thread.Id {
    if (builtin.os.tag == .linux) return @bitCast(std.os.linux.gettid());
    return std.Thread.getCurrentId();
}
