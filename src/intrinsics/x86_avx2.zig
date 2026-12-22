const Bytes32 = @Vector(32, u8);

// A direct call avoids assigning an intrinsic address to a Debug local.
pub inline fn shuffleBytes(value: Bytes32, indices: Bytes32) Bytes32 {
    return @extern(*const fn (Bytes32, Bytes32) callconv(.c) Bytes32, .{
        .name = "llvm.x86.avx2.pshuf.b",
    })(value, indices);
}
