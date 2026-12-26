//! Portable SIMD kernels. CPU selection belongs to the generated kernel module.
pub const version = "0.1.0";
pub const Width = @import("block.zig").Width;
pub const Block = @import("block.zig").Block;
pub const map = @import("algorithms.zig").map;
pub const zip = @import("algorithms.zig").zip;
pub const countIf = @import("algorithms.zig").countIf;
pub const findFirst = @import("algorithms.zig").findFirst;
pub const filterInto = @import("algorithms.zig").filterInto;
pub const FilterResult = @import("algorithms.zig").FilterResult;
pub const compressBitmapInto = @import("bitmap_compress.zig").compressBitmapInto;
pub const expandBitmapInto = @import("bitmap_expand.zig").expandBitmapInto;
pub const sumOrdered = @import("reduce.zig").sumOrdered;
pub const sumTree = @import("reduce.zig").sumTree;
pub const sumOrderedAs = @import("reduce.zig").sumOrderedAs;
pub const sumTreeAs = @import("reduce.zig").sumTreeAs;
pub const minMaxInt = @import("reduce.zig").minMaxInt;
pub const Overflow = @import("reduce.zig").Overflow;
pub const intrinsics = @import("intrinsics/root.zig");

test {
    _ = @import("core_tests.zig");
    _ = @import("reduce_tests.zig");
    _ = @import("reduce/minmax_tests.zig");
    _ = @import("reduce/saturating_tests.zig");
    _ = @import("ops_tests.zig");
    _ = @import("ops/arith_tests.zig");
    _ = @import("ops/bits_tests.zig");
    _ = @import("ops/convert_tests.zig");
    _ = @import("ops/extended_tests.zig");
    _ = @import("ops/compact_byte_tests.zig");
    _ = @import("ops/find_tests.zig");
    _ = @import("ops/tail_tests.zig");
    _ = @import("ops/transform_tests.zig");
    _ = @import("interleaved_tests.zig");
    _ = @import("bitmap_compress_tests.zig");
    _ = @import("bitmap_expand_tests.zig");
    _ = @import("bitmap_window_test.zig");
}
