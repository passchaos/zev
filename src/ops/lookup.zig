const std = @import("std");
const builtin = @import("builtin");
const isa = @import("../intrinsics/root.zig");
const neon = @import("lookup_neon.zig");
const x86 = @import("lookup_x86.zig");
const has_neon = builtin.cpu.arch == .aarch64 and std.Target.aarch64.featureSetHas(builtin.cpu.features, .neon);
const use_wide_neon = has_neon and builtin.zig_backend == .stage2_llvm;
const llvm_x86 = builtin.cpu.arch == .x86_64 and builtin.zig_backend == .stage2_llvm;
const use_ssse3 = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .ssse3);
const use_avx2 = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx2);
const use_vbmi = llvm_x86 and std.Target.x86.featureSetHas(builtin.cpu.features, .avx512vbmi);
const use_vbmi_vl = use_vbmi and std.Target.x86.featureSetHas(builtin.cpu.features, .avx512vl);

/// Dynamic byte lookup has one portable contract at every logical width.
pub fn Of(comptime D: type) type {
    return struct {
        const V = D.V;
        const N = D.N;

        fn requireBytes() void {
            if (D.T != u8) @compileError("zev table lookup requires u8 elements");
        }

        /// Index the entire vector; indices >= N produce zero.
        pub inline fn tableLookup(table: V, indices: V) V {
            requireBytes();
            if (!@inComptime()) {
                if (comptime N == 16 and has_neon)
                    return isa.aarch64.tableLookup(table, indices);
                if (comptime use_wide_neon and (N == 32 or N == 64))
                    return neon.lookup(N, table, indices);
                if (comptime (N == 64 and use_vbmi) or (N == 32 and use_vbmi_vl))
                    return x86.vbmi(N, table, indices);
                if (comptime use_avx2 and (N == 32 or N == 64))
                    return x86.avx2(N, N, table, indices);
                if (comptime use_ssse3 and (N == 8 or N == 16 or N == 32 or N == 64))
                    return x86.ssse3(N, N, table, indices);
            }
            const values: [N]u8 = table;
            const offsets: [N]u8 = indices;
            var result: [N]u8 = @splat(0);
            for (offsets, 0..) |offset, lane| {
                if (offset < N) result[lane] = values[offset];
            }
            return result;
        }

        /// Index a followed by b; indices >= 2*N produce zero. The lookup is
        /// global, including when N spans several physical SIMD registers.
        pub inline fn tableLookup2(a: V, b: V, indices: V) V {
            requireBytes();
            if (!@inComptime()) {
                if (comptime use_wide_neon and (N == 16 or N == 32))
                    return neon.lookup2(N, a, b, indices);
                if (comptime (N == 64 and use_vbmi) or ((N == 16 or N == 32) and use_vbmi_vl))
                    return x86.vbmi2Tables(N, a, b, indices);
                if (comptime use_avx2 and (N == 32 or N == 64))
                    return x86.avx2(N, 2 * N, @bitCast([2]V{ a, b }), indices);
                if (comptime use_ssse3 and (N == 8 or N == 16 or N == 32 or N == 64))
                    return x86.ssse3(N, 2 * N, @bitCast([2]V{ a, b }), indices);
            }
            // A wrapping subtraction puts indices below N out of the second
            // table's range. N <= 64 keeps every out-of-range index invalid.
            return tableLookup(a, indices) | tableLookup(b, indices -% D.splat(N));
        }
    };
}
