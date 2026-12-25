const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);
const Dwords4 = @Vector(4, i32);
const Dwords = @Vector(8, i32);
const Qwords2 = @Vector(2, i64);

// A direct call avoids assigning an intrinsic address to a Debug local.
pub inline fn shuffleBytes128(value: Bytes16, indices: Bytes16) Bytes16 {
    return @extern(*const fn (Bytes16, Bytes16) callconv(.c) Bytes16, .{
        .name = "llvm.x86.ssse3.pshuf.b.128",
    })(value, indices);
}

pub inline fn shuffleBytes(value: Bytes32, indices: Bytes32) Bytes32 {
    return @extern(*const fn (Bytes32, Bytes32) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.pshuf.b",
    })(value, indices);
}

pub inline fn permuteDwords(data: Dwords, control: Dwords) Dwords {
    return @extern(*const fn (Dwords, Dwords) callconv(.c) Dwords, .{
        .name = "llvm.x86.avx2.permd",
    })(data, control);
}

pub inline fn maskloadDwords128(src: [*]const u8, mask: Dwords4) Dwords4 {
    return @extern(*const fn ([*]const u8, Dwords4) callconv(.c) Dwords4, .{
        .name = "llvm.x86.avx2.maskload.d",
    })(src, mask);
}

pub inline fn maskloadDwords(src: [*]const i32, mask: Dwords) Dwords {
    return @extern(*const fn ([*]const i32, Dwords) callconv(.c) Dwords, .{
        .name = "llvm.x86.avx2.maskload.d.256",
    })(src, mask);
}

pub inline fn maskstoreDwords128(dst: [*]u8, mask: Dwords4, value: Dwords4) void {
    @extern(*const fn ([*]u8, Dwords4, Dwords4) callconv(.c) void, .{
        .name = "llvm.x86.avx2.maskstore.d",
    })(dst, mask, value);
}

pub inline fn maskloadQwords128(src: [*]const u8, mask: Qwords2) Qwords2 {
    return @extern(*const fn ([*]const u8, Qwords2) callconv(.c) Qwords2, .{
        .name = "llvm.x86.avx2.maskload.q",
    })(src, mask);
}
