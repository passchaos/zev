#!/usr/bin/env python3
"""Recreate the compiler-selected blending prototype for the replay bench."""
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
source = path.read_text()
start = source.index("inline fn mixLanes(")
end = source.index("inline fn joinLanes(", start)
source = source[:start] + """inline fn mixLanes(
    first: anytype,
    middle: @TypeOf(first),
    last: @TypeOf(first),
    comptime first_end: usize,
    comptime last_start: usize,
) @TypeOf(first) {
    const vector = @typeInfo(@TypeOf(first)).vector;
    const lanes_per_half = vector.len / 2;
    const from_first: @Vector(vector.len, bool) = comptime blk: {
        var mask: [vector.len]bool = undefined;
        for (&mask, 0..) |*bit, i| bit.* = i % lanes_per_half < first_end;
        break :blk mask;
    };
    const from_last: @Vector(vector.len, bool) = comptime blk: {
        var mask: [vector.len]bool = undefined;
        for (&mask, 0..) |*bit, i| bit.* = i % lanes_per_half >= last_start;
        break :blk mask;
    };
    const first_and_middle = @select(vector.child, from_first, first, middle);
    return @select(vector.child, from_last, last, first_and_middle);
}

""" + source[end:]
source, matches = re.subn(r"mixLanes\(([rgb], [rgb], [rgb])\)", r"mixLanes(\1, 6, 11)", source)
assert matches == 3
source, matches = re.subn(r"mixWordLanes\(([rgb], [rgb], [rgb])\)", r"@bitCast(mixLanes(\1, 3, 6))", source)
assert matches == 3
path.write_text(source)
