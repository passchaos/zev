const Bytes16 = @Vector(16, u8);
const Bytes32 = @Vector(32, u8);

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
