const std = @import("std");
const zev = @import("zev");
const bench_options = @import("bench_options");

extern fn hwy_f32_muladd_sum(a: [*]const f32, b: [*]const f32, c: [*]const f32, len: usize) f32;
extern fn hwy_f32_muladd_store(a: [*]const f32, b: [*]const f32, c: [*]const f32, out: [*]f32, len: usize) void;
extern fn hwy_f32_sqrt_store(data: [*]const f32, out: [*]f32, len: usize) void;
extern fn hwy_f64_sqrt_store(data: [*]const f64, out: [*]f64, len: usize) void;
extern fn hwy_f32_complex_mul_abs2_sum(ar: [*]const f32, ai: [*]const f32, br: [*]const f32, bi: [*]const f32, len: usize) f32;
extern fn hwy_f32_reverse_checksum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_affine_sum(data: [*]const f32, len: usize, scale: f32, bias: f32) f32;
extern fn hwy_f32_positive_affine_sum(data: [*]const f32, len: usize, scale: f32, bias: f32) f32;
extern fn hwy_f32_negative_affine_sum(data: [*]const f32, len: usize, scale: f32, bias: f32) f32;
extern fn hwy_f32_abs_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_masked_abs_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_minmax_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_clamp_sum(data: [*]const f32, len: usize, lo: f32, hi: f32) f32;
extern fn hwy_f32_masked_clamp_sum(data: [*]const f32, len: usize, lo: f32, hi: f32) f32;
extern fn hwy_f32_filter_sum(data: [*]const f32, len: usize, threshold: f32) f32;
extern fn hwy_f32_positive_sum(data: [*]const f32, len: usize, threshold: f32) f32;
extern fn hwy_f32_count_eq(data: [*]const f32, len: usize, value: f32) u64;
extern fn hwy_f32_count_ne(data: [*]const f32, len: usize, value: f32) u64;
extern fn hwy_f32_count_lt(data: [*]const f32, len: usize, threshold: f32) u64;
extern fn hwy_f32_count_gt(data: [*]const f32, len: usize, threshold: f32) u64;
extern fn hwy_f32_count_le(data: [*]const f32, len: usize, threshold: f32) u64;
extern fn hwy_f32_count_ge(data: [*]const f32, len: usize, threshold: f32) u64;
extern fn hwy_f32_count_range(data: [*]const f32, len: usize, lo: f32, hi: f32) u64;
extern fn hwy_f32_count_closed_range(data: [*]const f32, len: usize, lo: f32, hi: f32) u64;
extern fn hwy_f32_dot_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_masked_dot_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_square_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_cube_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_positive_cube_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_negative_cube_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_quartic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_positive_quartic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_negative_quartic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_quintic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_positive_quintic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_sextic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_octic_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_masked_square_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_negative_square_sum(data: [*]const f32, len: usize) f32;
extern fn hwy_f32_squared_distance_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_masked_squared_distance_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_negative_squared_distance_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_l1_distance_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_masked_l1_distance_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_negative_l1_distance_sum(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_cosine_similarity(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f32_masked_cosine_similarity(a: [*]const f32, b: [*]const f32, len: usize) f32;
extern fn hwy_f64_muladd_sum(a: [*]const f64, b: [*]const f64, c: [*]const f64, len: usize) f64;
extern fn hwy_f64_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_affine_sum(data: [*]const f64, len: usize, scale: f64, bias: f64) f64;
extern fn hwy_f64_positive_affine_sum(data: [*]const f64, len: usize, scale: f64, bias: f64) f64;
extern fn hwy_f64_negative_affine_sum(data: [*]const f64, len: usize, scale: f64, bias: f64) f64;
extern fn hwy_f64_abs_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_masked_abs_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_minmax_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_clamp_sum(data: [*]const f64, len: usize, lo: f64, hi: f64) f64;
extern fn hwy_f64_masked_clamp_sum(data: [*]const f64, len: usize, lo: f64, hi: f64) f64;
extern fn hwy_f64_filter_sum(data: [*]const f64, len: usize, threshold: f64) f64;
extern fn hwy_f64_positive_sum(data: [*]const f64, len: usize, threshold: f64) f64;
extern fn hwy_f64_count_ne(data: [*]const f64, len: usize, value: f64) u64;
extern fn hwy_f64_count_lt(data: [*]const f64, len: usize, threshold: f64) u64;
extern fn hwy_f64_count_ge(data: [*]const f64, len: usize, threshold: f64) u64;
extern fn hwy_f64_dot_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_masked_dot_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_square_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_cube_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_positive_cube_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_negative_cube_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_quartic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_positive_quartic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_negative_quartic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_quintic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_positive_quintic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_sextic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_positive_sextic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_negative_sextic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_octic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_positive_octic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_negative_octic_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_masked_square_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_negative_square_sum(data: [*]const f64, len: usize) f64;
extern fn hwy_f64_squared_distance_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_masked_squared_distance_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_negative_squared_distance_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_l1_distance_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_masked_l1_distance_sum(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_cosine_similarity(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_masked_cosine_similarity(a: [*]const f64, b: [*]const f64, len: usize) f64;
extern fn hwy_f64_complex_mul_abs2_sum(ar: [*]const f64, ai: [*]const f64, br: [*]const f64, bi: [*]const f64, len: usize) f64;
extern fn hwy_f64_reverse_checksum(data: [*]const f64, len: usize) f64;
extern fn hwy_i8_reverse_checksum(data: [*]const i8, len: usize) i64;
extern fn hwy_i8_minmax_sum(data: [*]const i8, len: usize) i64;
extern fn hwy_i8_masked_minmax_sum(data: [*]const i8, len: usize) i64;
extern fn hwy_i8_clamp_sum(data: [*]const i8, len: usize, lo: i8, hi: i8) i64;
extern fn hwy_i8_masked_clamp_sum(data: [*]const i8, len: usize, lo: i8, hi: i8) i64;
extern fn hwy_i8_abs_sum(data: [*]const i8, len: usize) i64;
extern fn hwy_i8_masked_abs_sum(data: [*]const i8, len: usize) i64;
extern fn hwy_i8_filter_sum(data: [*]const i8, len: usize, threshold: i8) i64;
extern fn hwy_i8_absdiff_sum(a: [*]const i8, b: [*]const i8, len: usize) u64;
extern fn hwy_i8_masked_absdiff_sum(a: [*]const i8, b: [*]const i8, len: usize) u64;
extern fn hwy_i8_count_eq(data: [*]const i8, len: usize, value: i8) u64;
extern fn hwy_i8_count_ne(data: [*]const i8, len: usize, value: i8) u64;
extern fn hwy_i8_count_lt(data: [*]const i8, len: usize, threshold: i8) u64;
extern fn hwy_i8_count_gt(data: [*]const i8, len: usize, threshold: i8) u64;
extern fn hwy_i8_count_le(data: [*]const i8, len: usize, threshold: i8) u64;
extern fn hwy_i8_count_ge(data: [*]const i8, len: usize, threshold: i8) u64;
extern fn hwy_i8_count_range(data: [*]const i8, len: usize, lo: i8, hi: i8) u64;
extern fn hwy_i8_count_closed_range(data: [*]const i8, len: usize, lo: i8, hi: i8) u64;
extern fn hwy_i16_absdiff_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_masked_absdiff_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_abs_sum(data: [*]const i16, len: usize) i64;
extern fn hwy_i16_masked_abs_sum(data: [*]const i16, len: usize) i64;
extern fn hwy_i16_filter_sum(data: [*]const i16, len: usize, threshold: i16) i64;
extern fn hwy_i16_clamp_sum(data: [*]const i16, len: usize, lo: i16, hi: i16) i64;
extern fn hwy_i16_masked_clamp_sum(data: [*]const i16, len: usize, lo: i16, hi: i16) i64;
extern fn hwy_i16_count_lt(data: [*]const i16, len: usize, threshold: i16) u64;
extern fn hwy_i16_count_eq(data: [*]const i16, len: usize, value: i16) u64;
extern fn hwy_i16_count_ne(data: [*]const i16, len: usize, value: i16) u64;
extern fn hwy_i16_count_gt(data: [*]const i16, len: usize, threshold: i16) u64;
extern fn hwy_i16_count_le(data: [*]const i16, len: usize, threshold: i16) u64;
extern fn hwy_i16_count_ge(data: [*]const i16, len: usize, threshold: i16) u64;
extern fn hwy_i16_count_range(data: [*]const i16, len: usize, lo: i16, hi: i16) u64;
extern fn hwy_i16_count_closed_range(data: [*]const i16, len: usize, lo: i16, hi: i16) u64;
extern fn hwy_i16_reverse_checksum(data: [*]const i16, len: usize) i64;
extern fn hwy_i16_minmax_sum(data: [*]const i16, len: usize) i64;
extern fn hwy_i16_masked_minmax_sum(data: [*]const i16, len: usize) i64;
extern fn hwy_i16_bitmix_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_masked_bitmix_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_shiftmix_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_rotmix_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_masked_rotmix_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_masked_shiftmix_sum(a: [*]const i16, b: [*]const i16, len: usize) u64;
extern fn hwy_i16_popcount_sum(data: [*]const i16, len: usize) u64;
extern fn hwy_u16_absdiff_sum(a: [*]const u16, b: [*]const u16, len: usize) u64;
extern fn hwy_u16_masked_absdiff_sum(a: [*]const u16, b: [*]const u16, len: usize) u64;
extern fn hwy_u16_clamp_sum(data: [*]const u16, len: usize, lo: u16, hi: u16) u64;
extern fn hwy_u16_masked_clamp_sum(data: [*]const u16, len: usize, lo: u16, hi: u16, threshold: u16) u64;
extern fn hwy_u16_minmax_sum(data: [*]const u16, len: usize) u64;
extern fn hwy_u16_masked_minmax_sum(data: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_bitmix_sum(a: [*]const u16, b: [*]const u16, len: usize) u64;
extern fn hwy_u16_masked_bitmix_sum(a: [*]const u16, b: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_shiftmix_sum(a: [*]const u16, b: [*]const u16, len: usize) u64;
extern fn hwy_u16_rotmix_sum(a: [*]const u16, b: [*]const u16, len: usize) u64;
extern fn hwy_u16_masked_rotmix_sum(a: [*]const u16, b: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_masked_shiftmix_sum(a: [*]const u16, b: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_popcount_sum(data: [*]const u16, len: usize) u64;
extern fn hwy_u16_filter_sum(data: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_count_lt(data: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_count_eq(data: [*]const u16, len: usize, value: u16) u64;
extern fn hwy_u16_count_ne(data: [*]const u16, len: usize, value: u16) u64;
extern fn hwy_u16_count_gt(data: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_count_le(data: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_count_ge(data: [*]const u16, len: usize, threshold: u16) u64;
extern fn hwy_u16_count_range(data: [*]const u16, len: usize, lo: u16, hi: u16) u64;
extern fn hwy_u16_count_closed_range(data: [*]const u16, len: usize, lo: u16, hi: u16) u64;
extern fn hwy_u16_reverse_checksum(data: [*]const u16, len: usize) u64;
extern fn hwy_i32_absdiff_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_masked_absdiff_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_clamp_sum(data: [*]const i32, len: usize, lo: i32, hi: i32) i64;
extern fn hwy_i32_masked_clamp_sum(data: [*]const i32, len: usize, lo: i32, hi: i32) i64;
extern fn hwy_i32_abs_sum(data: [*]const i32, len: usize) i64;
extern fn hwy_i32_masked_abs_sum(data: [*]const i32, len: usize) i64;
extern fn hwy_i32_filter_sum(data: [*]const i32, len: usize, threshold: i32) i64;
extern fn hwy_i32_reverse_checksum(data: [*]const i32, len: usize) i64;
extern fn hwy_i32_minmax_sum(data: [*]const i32, len: usize) i64;
extern fn hwy_i32_masked_minmax_sum(data: [*]const i32, len: usize) i64;
extern fn hwy_i32_bitmix_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_masked_bitmix_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_shiftmix_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_rotmix_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_masked_rotmix_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_masked_shiftmix_sum(a: [*]const i32, b: [*]const i32, len: usize) u64;
extern fn hwy_i32_popcount_sum(data: [*]const i32, len: usize) u64;
extern fn hwy_i32_masked_popcount_sum(data: [*]const i32, len: usize) u64;
extern fn hwy_i32_count_eq(data: [*]const i32, len: usize, value: i32) u64;
extern fn hwy_i32_count_ne(data: [*]const i32, len: usize, value: i32) u64;
extern fn hwy_i32_count_lt(data: [*]const i32, len: usize, threshold: i32) u64;
extern fn hwy_i32_count_gt(data: [*]const i32, len: usize, threshold: i32) u64;
extern fn hwy_i32_count_le(data: [*]const i32, len: usize, threshold: i32) u64;
extern fn hwy_i32_count_ge(data: [*]const i32, len: usize, threshold: i32) u64;
extern fn hwy_i32_count_range(data: [*]const i32, len: usize, lo: i32, hi: i32) u64;
extern fn hwy_i32_count_closed_range(data: [*]const i32, len: usize, lo: i32, hi: i32) u64;
extern fn hwy_i64_reverse_checksum(data: [*]const i64, len: usize) i64;
extern fn hwy_i64_absdiff_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_masked_absdiff_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_clamp_sum(data: [*]const i64, len: usize, lo: i64, hi: i64) i64;
extern fn hwy_i64_masked_clamp_sum(data: [*]const i64, len: usize, lo: i64, hi: i64) i64;
extern fn hwy_i64_abs_sum(data: [*]const i64, len: usize) i64;
extern fn hwy_i64_masked_abs_sum(data: [*]const i64, len: usize) i64;
extern fn hwy_i64_filter_sum(data: [*]const i64, len: usize, threshold: i64) i64;
extern fn hwy_i64_minmax_sum(data: [*]const i64, len: usize) i64;
extern fn hwy_i64_masked_minmax_sum(data: [*]const i64, len: usize) i64;
extern fn hwy_i64_popcount_sum(data: [*]const i64, len: usize) u64;
extern fn hwy_i64_masked_popcount_sum(data: [*]const i64, len: usize) u64;
extern fn hwy_i64_bitmix_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_masked_bitmix_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_shiftmix_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_rotmix_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_masked_rotmix_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_masked_shiftmix_sum(a: [*]const i64, b: [*]const i64, len: usize) u64;
extern fn hwy_i64_count_eq(data: [*]const i64, len: usize, value: i64) u64;
extern fn hwy_i64_count_ne(data: [*]const i64, len: usize, value: i64) u64;
extern fn hwy_i64_count_lt(data: [*]const i64, len: usize, threshold: i64) u64;
extern fn hwy_i64_count_gt(data: [*]const i64, len: usize, threshold: i64) u64;
extern fn hwy_i64_count_le(data: [*]const i64, len: usize, threshold: i64) u64;
extern fn hwy_i64_count_ge(data: [*]const i64, len: usize, threshold: i64) u64;
extern fn hwy_i64_count_range(data: [*]const i64, len: usize, lo: i64, hi: i64) u64;
extern fn hwy_i64_count_closed_range(data: [*]const i64, len: usize, lo: i64, hi: i64) u64;
extern fn hwy_u32_absdiff_sum(a: [*]const u32, b: [*]const u32, len: usize) u64;
extern fn hwy_u32_masked_absdiff_sum(a: [*]const u32, b: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_minmax_sum(data: [*]const u32, len: usize) u64;
extern fn hwy_u32_masked_minmax_sum(data: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_clamp_sum(data: [*]const u32, len: usize, lo: u32, hi: u32) u64;
extern fn hwy_u32_masked_clamp_sum(data: [*]const u32, len: usize, lo: u32, hi: u32, threshold: u32) u64;
extern fn hwy_u32_filter_sum(data: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_count_eq(data: [*]const u32, len: usize, value: u32) u64;
extern fn hwy_u32_count_ne(data: [*]const u32, len: usize, value: u32) u64;
extern fn hwy_u32_count_lt(data: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_count_gt(data: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_count_le(data: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_count_ge(data: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_count_range(data: [*]const u32, len: usize, lo: u32, hi: u32) u64;
extern fn hwy_u32_count_closed_range(data: [*]const u32, len: usize, lo: u32, hi: u32) u64;
extern fn hwy_u32_bitmix_sum(a: [*]const u32, b: [*]const u32, len: usize) u64;
extern fn hwy_u32_masked_bitmix_sum(a: [*]const u32, b: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_shiftmix_sum(a: [*]const u32, b: [*]const u32, len: usize) u64;
extern fn hwy_u32_rotmix_sum(a: [*]const u32, b: [*]const u32, len: usize) u64;
extern fn hwy_u32_masked_rotmix_sum(a: [*]const u32, b: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_masked_shiftmix_sum(a: [*]const u32, b: [*]const u32, len: usize, threshold: u32) u64;
extern fn hwy_u32_popcount_sum(data: [*]const u32, len: usize) u64;
extern fn hwy_u64_popcount_sum(data: [*]const u64, len: usize) u64;
extern fn hwy_u64_masked_popcount_sum(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_count_eq(data: [*]const u64, len: usize, value: u64) u64;
extern fn hwy_u64_count_ne(data: [*]const u64, len: usize, value: u64) u64;
extern fn hwy_u64_count_lt(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_count_gt(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_count_le(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_count_ge(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_count_range(data: [*]const u64, len: usize, lo: u64, hi: u64) u64;
extern fn hwy_u64_count_closed_range(data: [*]const u64, len: usize, lo: u64, hi: u64) u64;
extern fn hwy_u64_minmax_sum(data: [*]const u64, len: usize) u64;
extern fn hwy_u64_masked_minmax_sum(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_clamp_sum(data: [*]const u64, len: usize, lo: u64, hi: u64) u64;
extern fn hwy_u64_masked_clamp_sum(data: [*]const u64, len: usize, lo: u64, hi: u64, threshold: u64) u64;
extern fn hwy_u64_filter_sum(data: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u8_filter_sum(data: [*]const u8, len: usize, threshold: u8) u64;
extern fn hwy_u8_clamp_sum(data: [*]const u8, len: usize, lo: u8, hi: u8) u64;
extern fn hwy_u8_masked_clamp_sum(data: [*]const u8, len: usize, lo: u8, hi: u8, threshold: u8) u64;
extern fn hwy_u8_count_lt(data: [*]const u8, len: usize, threshold: u8) u64;
extern fn hwy_u8_count_eq(data: [*]const u8, len: usize, value: u8) u64;
extern fn hwy_u8_count_ne(data: [*]const u8, len: usize, value: u8) u64;
extern fn hwy_u8_count_gt(data: [*]const u8, len: usize, threshold: u8) u64;
extern fn hwy_u8_count_le(data: [*]const u8, len: usize, threshold: u8) u64;
extern fn hwy_u8_count_ge(data: [*]const u8, len: usize, threshold: u8) u64;
extern fn hwy_u8_count_range(data: [*]const u8, len: usize, lo: u8, hi: u8) u64;
extern fn hwy_u8_count_closed_range(data: [*]const u8, len: usize, lo: u8, hi: u8) u64;
extern fn hwy_u8_reverse_checksum(data: [*]const u8, len: usize) u64;
extern fn hwy_u32_reverse_checksum(data: [*]const u32, len: usize) u64;
extern fn hwy_u64_reverse_checksum(data: [*]const u64, len: usize) u64;
extern fn hwy_u32_gather_stride_sum(data: [*]const u32, rows: usize, stride: usize) u64;
extern fn hwy_u64_gather_stride_sum(data: [*]const u64, rows: usize, stride: usize) u64;
extern fn hwy_u32_scatter_stride_store(data: [*]const u32, out: [*]u32, rows: usize, stride: usize) void;
extern fn hwy_u64_scatter_stride_store(data: [*]const u64, out: [*]u64, rows: usize, stride: usize) void;
extern fn hwy_u64_bitmix_sum(a: [*]const u64, b: [*]const u64, len: usize) u64;
extern fn hwy_u64_masked_bitmix_sum(a: [*]const u64, b: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_shiftmix_sum(a: [*]const u64, b: [*]const u64, len: usize) u64;
extern fn hwy_u64_rotmix_sum(a: [*]const u64, b: [*]const u64, len: usize) u64;
extern fn hwy_u64_masked_rotmix_sum(a: [*]const u64, b: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u64_masked_shiftmix_sum(a: [*]const u64, b: [*]const u64, len: usize, threshold: u64) u64;
extern fn hwy_u8_minmax_sum(data: [*]const u8, len: usize) u64;
extern fn hwy_u8_masked_minmax_sum(data: [*]const u8, len: usize, threshold: u8) u64;
extern fn hwy_u8_satadd_blend_store(a: [*]const u8, b: [*]const u8, out: [*]u8, len: usize) void;

const F64MuladdFn = *const fn ([]const f64, []const f64, []const f64) f64;
const I16AbsdiffFn = *const fn ([]const i16, []const i16) u64;
const I32ClampFn = *const fn ([]const i32, i32, i32) i64;
const U32FilterFn = *const fn ([]const u32, u32) u64;
const U32BitmixFn = *const fn ([]const u32, []const u32) u64;
const U32GatherStrideFn = *const fn ([]const u32, usize, usize) u64;
const U32ScatterStrideFn = *const fn ([]const u32, []u32, usize, usize) void;
const U64BitmixFn = *const fn ([]const u64, []const u64) u64;
const U8SataddBlendStoreFn = *const fn ([]const u8, []const u8, []u8) void;

const BenchmarkResult = struct {
    zev_ns: i96,
    highway_ns: i96,
    zev_total_ns: i96,
    highway_total_ns: i96,
    zev_value: f64,
    highway_value: f64,

    fn zevNsPerIter(self: BenchmarkResult, iterations: usize) f64 {
        return nsPerIter(self.zev_ns, iterations);
    }

    fn highwayNsPerIter(self: BenchmarkResult, iterations: usize) f64 {
        return nsPerIter(self.highway_ns, iterations);
    }

    fn zevAvgNsPerIter(self: BenchmarkResult, iterations: usize, repeats: usize) f64 {
        return nsPerIter(self.zev_total_ns, iterations * repeats);
    }

    fn highwayAvgNsPerIter(self: BenchmarkResult, iterations: usize, repeats: usize) f64 {
        return nsPerIter(self.highway_total_ns, iterations * repeats);
    }

    fn ratio(self: BenchmarkResult) f64 {
        return @as(f64, @floatFromInt(self.highway_ns)) / @as(f64, @floatFromInt(self.zev_ns));
    }

    fn avgRatio(self: BenchmarkResult) f64 {
        return @as(f64, @floatFromInt(self.highway_total_ns)) / @as(f64, @floatFromInt(self.zev_total_ns));
    }
};

fn nsPerIter(ns: i96, iterations: usize) f64 {
    return @as(f64, @floatFromInt(ns)) / @as(f64, @floatFromInt(iterations));
}

fn nowNs(io: std.Io) i96 {
    return std.Io.Clock.now(.awake, io).nanoseconds;
}

fn nextRandom(state: *u64) u32 {
    state.* = state.* *% 6364136223846793005 +% 1442695040888963407;
    return @truncate(state.* >> 32);
}

fn fillInputs(a: []f32, b: []f32, c: []f32, sqrt_data: []f32, data: []u32, data_b: []u32, bytes_a: []u8, bytes_b: []u8) void {
    var state: u64 = 0x9e37_79b9_7f4a_7c15;
    for (a, b, c, sqrt_data, data, data_b, bytes_a, bytes_b) |*av, *bv, *cv, *sv, *dv, *ev, *ba, *bb| {
        const x = nextRandom(&state);
        const y = nextRandom(&state);
        const z = nextRandom(&state);
        av.* = @as(f32, @floatFromInt(x % 2048)) * 0.001 - 1.0;
        bv.* = @as(f32, @floatFromInt(y % 2048)) * 0.002 - 2.0;
        cv.* = @as(f32, @floatFromInt(z % 2048)) * 0.003 - 3.0;
        sv.* = @as(f32, @floatFromInt((x ^ y ^ z) % 4096)) * 0.001 + 0.001;
        dv.* = (x ^ (y << 1) ^ (z >> 1)) & 0x000f_ffff;
        ev.* = (z ^ (x << 3) ^ (y >> 2)) & 0x000f_ffff;
        ba.* = @truncate(x);
        bb.* = @truncate(y >> 8);
    }
}

fn fillI8Inputs(data: []i8) void {
    var state: u64 = 0x4f6d_7c9a_1357_2468;
    for (data) |*value| {
        const x = nextRandom(&state);
        value.* = @as(i8, @intCast(@as(i16, @intCast(x % 8)) - 4));
    }
}

fn fillI8RhsInputs(data: []i8) void {
    var state: u64 = 0x8e47_2d51_b96c_03af;
    for (data) |*value| {
        const x = nextRandom(&state);
        value.* = @as(i8, @intCast(@as(i16, @intCast((x >> 5) % 8)) - 4));
    }
}

fn fillI16Inputs(a: []i16, b: []i16) void {
    var state: u64 = 0x517c_c1b7_2722_0a95;
    for (a, b) |*av, *bv| {
        const x = nextRandom(&state);
        const y = nextRandom(&state);
        av.* = @as(i16, @intCast(@as(i32, @intCast(x % 128)) - 64));
        bv.* = @as(i16, @intCast(@as(i32, @intCast((y >> 8) % 128)) - 64));
    }
}

fn fillU16Inputs(a: []u16, b: []u16) void {
    var state: u64 = 0x2d7e_1c35_a9b4_0678;
    for (a, b) |*av, *bv| {
        const x = nextRandom(&state);
        const y = nextRandom(&state);
        av.* = @intCast(x % 2048);
        bv.* = @intCast((y >> 8) % 2048);
    }
}

fn fillF64Inputs(a: []f64, b: []f64, c: []f64) void {
    var state: u64 = 0xd1b5_4a32_d192_ed03;
    for (a, b, c) |*av, *bv, *cv| {
        const x = nextRandom(&state);
        const y = nextRandom(&state);
        const z = nextRandom(&state);
        av.* = @as(f64, @floatFromInt(x % 4096)) * 0.0005 - 1.0;
        bv.* = @as(f64, @floatFromInt(y % 4096)) * 0.0007 - 1.5;
        cv.* = @as(f64, @floatFromInt(z % 4096)) * 0.0009 - 2.0;
    }
}

fn fillI32Inputs(data: []i32) void {
    var state: u64 = 0xa53c_49e1_d7b4_8f6d;
    for (data) |*value| {
        const x = nextRandom(&state);
        value.* = @as(i32, @intCast(x % 4096)) - 2048;
    }
}

fn fillI32RhsInputs(data: []i32) void {
    var state: u64 = 0xf09d_b7c1_5a39_2e84;
    for (data) |*value| {
        const x = nextRandom(&state);
        value.* = @as(i32, @intCast((x >> 3) % 4096)) - 2048;
    }
}

fn fillU64Inputs(a: []u64, b: []u64) void {
    var state: u64 = 0x84a5_4910_3192_03d7;
    for (a, b) |*av, *bv| {
        const x0 = nextRandom(&state);
        const x1 = nextRandom(&state);
        const y0 = nextRandom(&state);
        const y1 = nextRandom(&state);
        av.* = (@as(u64, x0) << 32) | x1;
        bv.* = (@as(u64, y0) << 32) | y1;
    }
}

fn fillI64Inputs(data: []i64) void {
    var state: u64 = 0xc6a4_a793_5bd1_e995;
    for (data) |*value| {
        const x = nextRandom(&state);
        value.* = @as(i64, @intCast(x % 4096)) - 2048;
    }
}

fn fillI64RhsInputs(data: []i64) void {
    var state: u64 = 0x5d92_91ac_4f37_b2e1;
    for (data) |*value| {
        const x = nextRandom(&state);
        value.* = @as(i64, @intCast((x >> 5) % 4096)) - 2048;
    }
}

noinline fn zevF32MuladdSum(a: []const f32, b: []const f32, c: []const f32) f32 {
    const V = zev.Native(f32);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const av = V.load(a[j..]);
            const bv = V.load(b[j..]);
            const cv = V.load(c[j..]);
            const fused = av.mulAdd(bv, cv);
            switch (chunk) {
                0 => acc0 = acc0.add(fused),
                1 => acc1 = acc1.add(fused),
                2 => acc2 = acc2.add(fused),
                3 => acc3 = acc3.add(fused),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const cv = V.load(c[i..]);
        acc = acc.add(av.mulAdd(bv, cv));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total += @mulAdd(f32, a[i], b[i], c[i]);
    }
    return total;
}

fn zevF64MuladdScalar(a: []const f64, b: []const f64, c: []const f64) f64 {
    var total: f64 = 0;
    for (a, b, c) |av, bv, cv| {
        total += @mulAdd(f64, av, bv, cv);
    }
    return total;
}

inline fn zevF64MuladdVectorSum(comptime V: type, a: []const f64, b: []const f64, c: []const f64) f64 {
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const cv = V.load(c[i..]);
        acc = acc.add(av.mulAdd(bv, cv));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total += @mulAdd(f64, a[i], b[i], c[i]);
    }
    return total;
}

fn zevF64MuladdNative(a: []const f64, b: []const f64, c: []const f64) f64 {
    return zevF64MuladdVectorSum(zev.Native(f64), a, b, c);
}

fn zevF64MuladdWide(a: []const f64, b: []const f64, c: []const f64) f64 {
    return zevF64MuladdVectorSum(zev.Fixed(f64, 512), a, b, c);
}

fn zevF64MuladdFixed1024(a: []const f64, b: []const f64, c: []const f64) f64 {
    return zevF64MuladdVectorSum(zev.Fixed(f64, 1024), a, b, c);
}

fn zevF64MuladdAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(F64MuladdFn) {
    const Registry = zev.DispatchRegistry(F64MuladdFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevF64MuladdScalar },
            .native = .{ .name = "native", .function = zevF64MuladdNative },
            .wide = .{ .name = "fixed512", .function = zevF64MuladdWide },
        },
        .features = features,
    };
}

noinline fn zevF64Sum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevF64AffineSum(data: []const f64, scale: f64, bias: f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const scale_v = V.splat(scale);
    const bias_v = V.splat(bias);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(data[i..]).mulAdd(scale_v, bias_v));
        acc1 = acc1.add(V.load(data[i + V.lane_count ..]).mulAdd(scale_v, bias_v));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).mulAdd(scale_v, bias_v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @mulAdd(f64, data[i], scale, bias);
    }
    return total;
}

noinline fn zevF64PositiveAffineSum(data: []const f64, scale: f64, bias: f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const scale_v = V.splat(scale);
    const bias_v = V.splat(bias);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(V.blend(v0.gt(zero), v0.mulAdd(scale_v, bias_v), zero));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(V.blend(v1.gt(zero), v1.mulAdd(scale_v, bias_v), zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.gt(zero), v.mulAdd(scale_v, bias_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) total += @mulAdd(f64, data[i], scale, bias);
    }
    return total;
}

noinline fn zevF64NegativeAffineSum(data: []const f64, scale: f64, bias: f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const scale_v = V.splat(scale);
    const bias_v = V.splat(bias);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.mulAdd(scale_v, bias_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += @mulAdd(f64, data[i], scale, bias);
    }
    return total;
}

noinline fn zevF64AbsSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).abs());
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += @abs(data[i]);
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(data[i..]).abs());
        acc1 = acc1.add(V.load(data[i + V.lane_count ..]).abs());
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).abs());
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @abs(data[i]);
    }
    return total;
}

noinline fn zevF64MaskedAbsSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.sub(V.load(data[i..]).min(zero));
        acc1 = acc1.sub(V.load(data[i + V.lane_count ..]).min(zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.sub(V.load(data[i..]).min(zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += -data[i];
    }
    return total;
}

noinline fn zevF64MinmaxSum(data: []const f64) f64 {
    if (data.len == 0) return 0.0;

    const V = zev.Fixed(f64, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = V.blend(v.lt(min_v), v, min_v);
        max_v = V.blend(v.gt(max_v), v, max_v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return min_value + max_value;
}

noinline fn zevF64ClampSum(data: []const f64, lo: f64, hi: f64) f64 {
    const V = zev.Fixed(f64, 512);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    if (data.len >= 8192) {
        var acc2 = V.zero();
        while (i + 3 * V.lane_count <= data.len) : (i += 3 * V.lane_count) {
            acc0 = acc0.add(V.load(data[i..]).clamp(lo_v, hi_v));
            acc1 = acc1.add(V.load(data[i + V.lane_count ..]).clamp(lo_v, hi_v));
            acc2 = acc2.add(V.load(data[i + 2 * V.lane_count ..]).clamp(lo_v, hi_v));
        }
        var acc = acc0.add(acc1).add(acc2);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += @min(@max(data[i], lo), hi);
        }
        return total;
    }

    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(data[i..]).clamp(lo_v, hi_v));
        acc1 = acc1.add(V.load(data[i + V.lane_count ..]).clamp(lo_v, hi_v));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevF64MaskedClampSum(data: []const f64, lo: f64, hi: f64) f64 {
    const V = zev.Fixed(f64, 512);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevF64PositiveSum(data: []const f64, threshold: f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    if (threshold == 0.0 and data.len < 8192) {
        while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
            acc0 = acc0.add(V.load(data[i..]).max(zero));
            acc1 = acc1.add(V.load(data[i + V.lane_count ..]).max(zero));
        }
        var acc = acc0.add(acc1);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).max(zero));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            if (data[i] > 0.0) total += data[i];
        }
        return total;
    }
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(V.blend(v0.gt(threshold_v), v0, zero));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(V.blend(v1.gt(threshold_v), v1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.gt(threshold_v), v, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > threshold) total += data[i];
    }
    return total;
}

noinline fn zevF64FilterSum(data: []const f64, threshold: f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    if (threshold == 0.0 and data.len < 8192) {
        while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
            acc0 = acc0.add(V.load(data[i..]).min(zero));
            acc1 = acc1.add(V.load(data[i + V.lane_count ..]).min(zero));
        }
        var acc = acc0.add(acc1);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).min(zero));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            if (data[i] < 0.0) total += data[i];
        }
        return total;
    }
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(V.blend(v0.lt(threshold_v), v0, zero));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(V.blend(v1.lt(threshold_v), v1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

inline fn zevF64CountNe(data: []const f64, value: f64) u64 {
    if (data.len < 8192) return zev.Fixed(f64, 512).countSliceNe(data, value);

    const V = zev.Fixed(f64, 1024);
    const U = zev.Fixed(u64, 1024);
    const value_v = V.splat(value);
    const one = U.splat(1);
    const zero = U.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const a = V.load(data[i..]);
        acc0 = acc0.add(a.ne(value_v).select(u64, one, zero));
        const b = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(b.ne(value_v).select(u64, one, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).ne(value_v).select(u64, one, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @intFromBool(data[i] != value);
    }
    return total;
}

inline fn zevF64CountLt(data: []const f64, threshold: f64) u64 {
    if (threshold == 0.0) {
        const V = zev.Fixed(f64, 1024);
        const U = zev.Fixed(u64, 1024);
        const one = U.splat(1);
        const zero_u = U.zero();
        const zero_f = V.zero();
        var acc = zero_u;
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).lt(zero_f).select(u64, one, zero_u));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += @intFromBool(data[i] < threshold);
        }
        return total;
    }
    return zev.Fixed(f64, 1024).countSliceLt(data, threshold);
}

inline fn zevF64CountGe(data: []const f64, threshold: f64) u64 {
    if (threshold == 0.0) return @as(u64, @intCast(data.len)) - zevF64CountLt(data, threshold);
    return zev.Fixed(f64, 1024).countSliceGe(data, threshold);
}

noinline fn zevF64DotSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(a[i..]).mul(V.load(b[i..])));
        acc1 = acc1.add(V.load(a[i + V.lane_count ..]).mul(V.load(b[i + V.lane_count ..])));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.add(V.load(a[i..]).mul(V.load(b[i..])));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total += a[i] * b[i];
    }
    return total;
}

noinline fn zevF64MaskedDotSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]).max(zero);
        acc0 = acc0.add(a0.mul(V.load(b[i..])));
        const a1 = V.load(a[i + V.lane_count ..]).max(zero);
        acc1 = acc1.add(a1.mul(V.load(b[i + V.lane_count ..])));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).max(zero);
        acc = acc.add(av.mul(V.load(b[i..])));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) total += a[i] * b[i];
    }
    return total;
}

noinline fn zevF64SquareSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            acc = acc.add(v.mul(v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += data[i] * data[i];
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(v0.mul(v0));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(v1.mul(v1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(v.mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i] * data[i];
    }
    return total;
}

noinline fn zevF64CubeSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            acc = acc.add(v.mul(v).mul(v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += data[i] * data[i] * data[i];
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(v0.mul(v0).mul(v0));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(v1.mul(v1).mul(v1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(v.mul(v).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i] * data[i] * data[i];
    }
    return total;
}

noinline fn zevF64PositiveCubeSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        acc = acc.add(v.mul(v).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) total += data[i] * data[i] * data[i];
    }
    return total;
}

noinline fn zevF64NegativeCubeSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).min(zero);
        acc = acc.add(v.mul(v).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += data[i] * data[i] * data[i];
    }
    return total;
}

noinline fn zevF64QuarticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            const squared = v.mul(v);
            acc = acc.add(squared.mul(squared));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            const squared = data[i] * data[i];
            total += squared * squared;
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        const squared0 = v0.mul(v0);
        acc0 = acc0.add(squared0.mul(squared0));
        const v1 = V.load(data[i + V.lane_count ..]);
        const squared1 = v1.mul(v1);
        acc1 = acc1.add(squared1.mul(squared1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        total += squared * squared;
    }
    return total;
}

noinline fn zevF64PositiveQuarticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared;
        }
    }
    return total;
}

noinline fn zevF64NegativeQuarticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).min(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared;
        }
    }
    return total;
}

noinline fn zevF64QuinticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        total += squared * squared * data[i];
    }
    return total;
}

noinline fn zevF64PositiveQuinticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared * data[i];
        }
    }
    return total;
}

noinline fn zevF64SexticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        total += squared * squared * squared;
    }
    return total;
}

noinline fn zevF64PositiveSexticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared * squared;
        }
    }
    return total;
}

noinline fn zevF64NegativeSexticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).min(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared * squared;
        }
    }
    return total;
}

noinline fn zevF64OcticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        const quartic = squared.mul(squared);
        acc = acc.add(quartic.mul(quartic));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        const quartic = squared * squared;
        total += quartic * quartic;
    }
    return total;
}

noinline fn zevF64PositiveOcticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        const squared = v.mul(v);
        const quartic = squared.mul(squared);
        acc = acc.add(quartic.mul(quartic));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) {
            const squared = data[i] * data[i];
            const quartic = squared * squared;
            total += quartic * quartic;
        }
    }
    return total;
}

noinline fn zevF64NegativeOcticSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).min(zero);
        const squared = v.mul(v);
        const quartic = squared.mul(squared);
        acc = acc.add(quartic.mul(quartic));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) {
            const squared = data[i] * data[i];
            const quartic = squared * squared;
            total += quartic * quartic;
        }
    }
    return total;
}

noinline fn zevF64MaskedSquareSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.gt(zero), v.mul(v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) total += data[i] * data[i];
    }
    return total;
}

noinline fn zevF64NegativeSquareSum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.mul(v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += data[i] * data[i];
    }
    return total;
}

noinline fn zevF64SquaredDistanceSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    if (a.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const diff = V.load(a[i..]).sub(V.load(b[i..]));
            acc = acc.add(diff.mul(diff));
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const diff0 = V.load(a[i..]).sub(V.load(b[i..]));
        acc0 = acc0.add(diff0.mul(diff0));
        const diff1 = V.load(a[i + V.lane_count ..]).sub(V.load(b[i + V.lane_count ..]));
        acc1 = acc1.add(diff1.mul(diff1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const diff = V.load(a[i..]).sub(V.load(b[i..]));
        acc = acc.add(diff.mul(diff));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        const diff = a[i] - b[i];
        total += diff * diff;
    }
    return total;
}

noinline fn zevF64MaskedSquaredDistanceSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..]));
        const squared = diff.mul(diff);
        acc = acc.add(V.blend(av.gt(zero), squared, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
    }
    return total;
}

noinline fn zevF64NegativeSquaredDistanceSumMediumSame3(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 512);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + 3 * V.lane_count <= a.len) : (i += 3 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..]));
        acc = acc.add(V.blend(a0.lt(zero), d0.mul(d0), zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..]));
        acc = acc.add(V.blend(a1.lt(zero), d1.mul(d1), zero));
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const d2 = a2.sub(V.load(b[i + 2 * V.lane_count ..]));
        acc = acc.add(V.blend(a2.lt(zero), d2.mul(d2), zero));
    }
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..]));
        const squared = diff.mul(diff);
        acc = acc.add(V.blend(av.lt(zero), squared, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0.0) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
    }
    return total;
}

noinline fn zevF64NegativeSquaredDistanceSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 512);
    const zero = V.zero();
    if (a.len < 2048) {
        var acc0 = zero;
        var acc1 = zero;
        var acc2 = zero;
        var acc3 = zero;
        var acc4 = zero;
        var acc5 = zero;
        var i: usize = 0;
        while (i + 6 * V.lane_count <= a.len) : (i += 6 * V.lane_count) {
            const a0 = V.load(a[i..]);
            const d0 = a0.sub(V.load(b[i..]));
            acc0 = acc0.add(V.blend(a0.lt(zero), d0.mul(d0), zero));
            const a1 = V.load(a[i + V.lane_count ..]);
            const d1 = a1.sub(V.load(b[i + V.lane_count ..]));
            acc1 = acc1.add(V.blend(a1.lt(zero), d1.mul(d1), zero));
            const a2 = V.load(a[i + 2 * V.lane_count ..]);
            const d2 = a2.sub(V.load(b[i + 2 * V.lane_count ..]));
            acc2 = acc2.add(V.blend(a2.lt(zero), d2.mul(d2), zero));
            const a3 = V.load(a[i + 3 * V.lane_count ..]);
            const d3 = a3.sub(V.load(b[i + 3 * V.lane_count ..]));
            acc3 = acc3.add(V.blend(a3.lt(zero), d3.mul(d3), zero));
            const a4 = V.load(a[i + 4 * V.lane_count ..]);
            const d4 = a4.sub(V.load(b[i + 4 * V.lane_count ..]));
            acc4 = acc4.add(V.blend(a4.lt(zero), d4.mul(d4), zero));
            const a5 = V.load(a[i + 5 * V.lane_count ..]);
            const d5 = a5.sub(V.load(b[i + 5 * V.lane_count ..]));
            acc5 = acc5.add(V.blend(a5.lt(zero), d5.mul(d5), zero));
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3).add(acc4).add(acc5);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const av = V.load(a[i..]);
            const diff = av.sub(V.load(b[i..]));
            const squared = diff.mul(diff);
            acc = acc.add(V.blend(av.lt(zero), squared, zero));
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            if (a[i] < 0.0) {
                const diff = a[i] - b[i];
                total += diff * diff;
            }
        }
        return total;
    }

    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var i: usize = 0;
    while (i + 3 * V.lane_count <= a.len) : (i += 3 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..]));
        acc0 = acc0.add(V.blend(a0.lt(zero), d0.mul(d0), zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..]));
        acc1 = acc1.add(V.blend(a1.lt(zero), d1.mul(d1), zero));
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const d2 = a2.sub(V.load(b[i + 2 * V.lane_count ..]));
        acc2 = acc2.add(V.blend(a2.lt(zero), d2.mul(d2), zero));
    }
    var acc = acc0.add(acc1).add(acc2);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..]));
        const squared = diff.mul(diff);
        acc = acc.add(V.blend(av.lt(zero), squared, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0.0) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
    }
    return total;
}

noinline fn zevF64L1DistanceSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    if (a.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            acc = acc.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            total += @abs(a[i] - b[i]);
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
        acc1 = acc1.add(V.load(a[i + V.lane_count ..]).sub(V.load(b[i + V.lane_count ..])).abs());
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total += @abs(a[i] - b[i]);
    }
    return total;
}

noinline fn zevF64MaskedL1DistanceSum(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 512);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..])).abs();
        acc0 = acc0.add(V.blend(a0.gt(zero), d0, zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..])).abs();
        acc1 = acc1.add(V.blend(a1.gt(zero), d1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..])).abs();
        acc = acc.add(V.blend(av.gt(zero), diff, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) total += @abs(a[i] - b[i]);
    }
    return total;
}

noinline fn zevF64CosineSimilarity(a: []const f64, b: []const f64) f64 {
    const V = zev.Native(f64);
    var dot_acc0 = V.zero();
    var dot_acc1 = V.zero();
    var dot_acc2 = V.zero();
    var dot_acc3 = V.zero();
    var a2_acc0 = V.zero();
    var a2_acc1 = V.zero();
    var a2_acc2 = V.zero();
    var a2_acc3 = V.zero();
    var b2_acc0 = V.zero();
    var b2_acc1 = V.zero();
    var b2_acc2 = V.zero();
    var b2_acc3 = V.zero();
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + V.lane_count * 2 ..]);
        const b2 = V.load(b[i + V.lane_count * 2 ..]);
        const a3 = V.load(a[i + V.lane_count * 3 ..]);
        const b3 = V.load(b[i + V.lane_count * 3 ..]);
        dot_acc0 = dot_acc0.add(a0.mul(b0));
        a2_acc0 = a2_acc0.add(a0.mul(a0));
        b2_acc0 = b2_acc0.add(b0.mul(b0));
        dot_acc1 = dot_acc1.add(a1.mul(b1));
        a2_acc1 = a2_acc1.add(a1.mul(a1));
        b2_acc1 = b2_acc1.add(b1.mul(b1));
        dot_acc2 = dot_acc2.add(a2.mul(b2));
        a2_acc2 = a2_acc2.add(a2.mul(a2));
        b2_acc2 = b2_acc2.add(b2.mul(b2));
        dot_acc3 = dot_acc3.add(a3.mul(b3));
        a2_acc3 = a2_acc3.add(a3.mul(a3));
        b2_acc3 = b2_acc3.add(b3.mul(b3));
    }
    var dot_acc = dot_acc0.add(dot_acc1).add(dot_acc2).add(dot_acc3);
    var a2_acc = a2_acc0.add(a2_acc1).add(a2_acc2).add(a2_acc3);
    var b2_acc = b2_acc0.add(b2_acc1).add(b2_acc2).add(b2_acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        dot_acc = dot_acc.add(av.mul(bv));
        a2_acc = a2_acc.add(av.mul(av));
        b2_acc = b2_acc.add(bv.mul(bv));
    }
    var dot_total = dot_acc.reduceAdd();
    var a2_total = a2_acc.reduceAdd();
    var b2_total = b2_acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        dot_total += a[i] * b[i];
        a2_total += a[i] * a[i];
        b2_total += b[i] * b[i];
    }
    return dot_total / @sqrt(a2_total * b2_total);
}

noinline fn zevF64MaskedCosineSimilarity(a: []const f64, b: []const f64) f64 {
    const V = zev.Fixed(f64, 512);
    const zero = V.zero();
    var dot_acc = zero;
    var a2_acc = zero;
    var b2_acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.gt(zero);
        const selected_a = V.blend(mask, av, zero);
        const selected_b = V.blend(mask, bv, zero);
        dot_acc = dot_acc.add(selected_a.mul(selected_b));
        a2_acc = a2_acc.add(selected_a.mul(selected_a));
        b2_acc = b2_acc.add(selected_b.mul(selected_b));
    }
    var dot_total = dot_acc.reduceAdd();
    var a2_total = a2_acc.reduceAdd();
    var b2_total = b2_acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) {
            dot_total += a[i] * b[i];
            a2_total += a[i] * a[i];
            b2_total += b[i] * b[i];
        }
    }
    return dot_total / @sqrt(a2_total * b2_total);
}

fn checksumF32(values: []const f32) f32 {
    var checksum: f32 = 0;
    for (values) |value| checksum += value;
    return checksum;
}

fn checksumF64(values: []const f64) f64 {
    var checksum: f64 = 0;
    for (values) |value| checksum += value;
    return checksum;
}

// Keep the store kernel as a separately optimized function, matching the
// external Highway baseline call shape and avoiding benchmark-corpus growth
// perturbing this tight loop through caller register allocation.
noinline fn zevF32MuladdStore(a: []const f32, b: []const f32, c: []const f32, out: []f32) void {
    const V = zev.Native(f32);
    var i: usize = 0;
    while (i + V.lane_count * 6 <= a.len) : (i += V.lane_count * 6) {
        inline for (0..6) |chunk| {
            const j = i + chunk * V.lane_count;
            const av = V.load(a[j..]);
            const bv = V.load(b[j..]);
            const cv = V.load(c[j..]);
            av.mulAdd(bv, cv).store(out[j..]);
        }
    }
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const cv = V.load(c[i..]);
        av.mulAdd(bv, cv).store(out[i..]);
    }
    while (i < a.len) : (i += 1) {
        out[i] = @mulAdd(f32, a[i], b[i], c[i]);
    }
}

noinline fn zevF32SqrtStore(data: []const f32, out: []f32) void {
    const V = zev.Native(f32);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        V.load(data[i..]).sqrt().store(out[i..]);
    }
    while (i < data.len) : (i += 1) {
        out[i] = @sqrt(data[i]);
    }
}

noinline fn zevF64SqrtStore(data: []const f64, out: []f64) void {
    const V = zev.Fixed(f64, 512);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        V.load(data[i..]).sqrt().store(out[i..]);
    }
    while (i < data.len) : (i += 1) {
        out[i] = @sqrt(data[i]);
    }
}

noinline fn zevF32Sum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevF32AffineSum(data: []const f32, scale: f32, bias: f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const scale_v = V.splat(scale);
    const bias_v = V.splat(bias);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).mulAdd(scale_v, bias_v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += @mulAdd(f32, data[i], scale, bias);
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(data[i..]).mulAdd(scale_v, bias_v));
        acc1 = acc1.add(V.load(data[i + V.lane_count ..]).mulAdd(scale_v, bias_v));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).mulAdd(scale_v, bias_v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @mulAdd(f32, data[i], scale, bias);
    }
    return total;
}

noinline fn zevF32PositiveAffineSum(data: []const f32, scale: f32, bias: f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const scale_v = V.splat(scale);
    const bias_v = V.splat(bias);
    const zero = V.zero();
    if (data.len < 2048) {
        var acc = zero;
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            acc = acc.add(V.blend(v.gt(zero), v.mulAdd(scale_v, bias_v), zero));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            if (data[i] > 0.0) total += @mulAdd(f32, data[i], scale, bias);
        }
        return total;
    }

    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(V.blend(v0.gt(zero), v0.mulAdd(scale_v, bias_v), zero));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(V.blend(v1.gt(zero), v1.mulAdd(scale_v, bias_v), zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.gt(zero), v.mulAdd(scale_v, bias_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) total += @mulAdd(f32, data[i], scale, bias);
    }
    return total;
}

noinline fn zevF32NegativeAffineSum(data: []const f32, scale: f32, bias: f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const scale_v = V.splat(scale);
    const bias_v = V.splat(bias);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.mulAdd(scale_v, bias_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += @mulAdd(f32, data[i], scale, bias);
    }
    return total;
}

noinline fn zevF32AbsSum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).abs());
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += @abs(data[i]);
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(data[i..]).abs());
        acc1 = acc1.add(V.load(data[i + V.lane_count ..]).abs());
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).abs());
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @abs(data[i]);
    }
    return total;
}

noinline fn zevF32MaskedAbsSum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const zero = V.zero();
    var acc = zero;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.abs(), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += -data[i];
    }
    return total;
}

noinline fn zevF32MinmaxSum(data: []const f32) f32 {
    if (data.len == 0) return 0.0;

    const V = zev.Fixed(f32, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = V.blend(v.lt(min_v), v, min_v);
        max_v = V.blend(v.gt(max_v), v, max_v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return min_value + max_value;
}

noinline fn zevF32ClampSum(data: []const f32, lo: f32, hi: f32) f32 {
    const V = zev.Native(f32);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var acc4 = V.zero();
    var acc5 = V.zero();
    var acc6 = V.zero();
    var acc7 = V.zero();
    var i: usize = 0;
    while (i + V.lane_count * 8 <= data.len) : (i += V.lane_count * 8) {
        inline for (0..8) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).clamp(lo_v, hi_v);
            switch (chunk) {
                0 => acc0 = acc0.add(v),
                1 => acc1 = acc1.add(v),
                2 => acc2 = acc2.add(v),
                3 => acc3 = acc3.add(v),
                4 => acc4 = acc4.add(v),
                5 => acc5 = acc5.add(v),
                6 => acc6 = acc6.add(v),
                7 => acc7 = acc7.add(v),
                else => unreachable,
            }
        }
    }
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).clamp(lo_v, hi_v);
            switch (chunk) {
                0 => acc0 = acc0.add(v),
                1 => acc1 = acc1.add(v),
                2 => acc2 = acc2.add(v),
                3 => acc3 = acc3.add(v),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3).add(acc4).add(acc5).add(acc6).add(acc7);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevF32MaskedClampSum(data: []const f32, lo: f32, hi: f32) f32 {
    const V = zev.Native(f32);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    if (lo <= 0.0 and hi >= 0.0) {
        while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
            inline for (0..4) |chunk| {
                const j = i + chunk * V.lane_count;
                const selected = V.load(data[j..]).min(zero).clamp(lo_v, hi_v);
                switch (chunk) {
                    0 => acc0 = acc0.add(selected),
                    1 => acc1 = acc1.add(selected),
                    2 => acc2 = acc2.add(selected),
                    3 => acc3 = acc3.add(selected),
                    else => unreachable,
                }
            }
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).min(zero).clamp(lo_v, hi_v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += @min(@max(@min(data[i], 0.0), lo), hi);
        }
        return total;
    }
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]);
            const selected = V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevF32PositiveSum(data: []const f32, threshold: f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(V.blend(v0.gt(threshold_v), v0, zero));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(V.blend(v1.gt(threshold_v), v1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.gt(threshold_v), v, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > threshold) total += data[i];
    }
    return total;
}

noinline fn zevF32FilterSum(data: []const f32, threshold: f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(V.blend(v0.lt(threshold_v), v0, zero));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(V.blend(v1.lt(threshold_v), v1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

inline fn zevF32CountEq(data: []const f32, value: f32) u64 {
    return zev.Fixed(f32, 1024).countSliceEq(data, value);
}

inline fn zevF32CountNe(data: []const f32, value: f32) u64 {
    if (value == 0.0) return @as(u64, @intCast(data.len)) - zevF32CountEq(data, value);
    return zev.Fixed(f32, 1024).countSliceNe(data, value);
}

inline fn zevF32CountLt(data: []const f32, threshold: f32) u64 {
    if (threshold == 0.0) {
        const V = zev.Fixed(f32, 1024);
        const U = zev.Fixed(u32, 1024);
        const one = U.splat(1);
        const zero_u = U.zero();
        const zero_f = V.zero();
        var acc = zero_u;
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).lt(zero_f).select(u32, one, zero_u));
        }
        var total = acc.reduceAddAs(u64);
        while (i < data.len) : (i += 1) {
            total += @intFromBool(data[i] < threshold);
        }
        return total;
    }
    return zev.Fixed(f32, 1024).countSliceLt(data, threshold);
}

inline fn zevF32CountGt(data: []const f32, threshold: f32) u64 {
    if (threshold == 0.0 and data.len >= 4096) {
        const V = zev.Fixed(f32, 1024);
        const U = zev.Fixed(u32, 1024);
        const one = U.splat(1);
        const zero_u = U.zero();
        const zero_f = V.zero();
        var acc = zero_u;
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).gt(zero_f).select(u32, one, zero_u));
        }
        var total = acc.reduceAddAs(u64);
        while (i < data.len) : (i += 1) {
            total += @intFromBool(data[i] > threshold);
        }
        return total;
    }
    return zev.Fixed(f32, 1024).countSliceGt(data, threshold);
}

inline fn zevF32CountLe(data: []const f32, threshold: f32) u64 {
    if (threshold == 0.0) {
        const V = zev.Fixed(f32, 1024);
        const U = zev.Fixed(u32, 1024);
        const one = U.splat(1);
        const zero_u = U.zero();
        const zero_f = V.zero();
        var acc = zero_u;
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            acc = acc.add(V.load(data[i..]).le(zero_f).select(u32, one, zero_u));
        }
        var total = acc.reduceAddAs(u64);
        while (i < data.len) : (i += 1) {
            total += @intFromBool(data[i] <= threshold);
        }
        return total;
    }
    return zev.Fixed(f32, 1024).countSliceLe(data, threshold);
}

inline fn zevF32CountGe(data: []const f32, threshold: f32) u64 {
    if (threshold == 0.0) return @as(u64, @intCast(data.len)) - zevF32CountLt(data, threshold);
    return zev.Fixed(f32, 1024).countSliceGe(data, threshold);
}

inline fn zevF32CountRange(data: []const f32, lo: f32, hi: f32) u64 {
    if (lo == 0.0 and hi == 0.001) return zevF32CountEq(data, 0.0);
    return zev.Fixed(f32, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevF32CountClosedRange(data: []const f32, lo: f32, hi: f32) u64 {
    if (lo == 0.0 and hi == 0.0) return zevF32CountEq(data, 0.0);
    return zev.Fixed(f32, 1024).countSliceInClosedRange(data, lo, hi);
}

noinline fn zevF32DotSum(a: []const f32, b: []const f32) f32 {
    if (a.len < 8192) {
        const V = zev.Native(f32);
        var acc0 = V.zero();
        var acc1 = V.zero();
        var acc2 = V.zero();
        var acc3 = V.zero();
        var i: usize = 0;
        while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
            acc0 = acc0.add(V.load(a[i..]).mul(V.load(b[i..])));
            acc1 = acc1.add(V.load(a[i + V.lane_count ..]).mul(V.load(b[i + V.lane_count ..])));
            acc2 = acc2.add(V.load(a[i + V.lane_count * 2 ..]).mul(V.load(b[i + V.lane_count * 2 ..])));
            acc3 = acc3.add(V.load(a[i + V.lane_count * 3 ..]).mul(V.load(b[i + V.lane_count * 3 ..])));
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            acc = acc.add(V.load(a[i..]).mul(V.load(b[i..])));
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            total += a[i] * b[i];
        }
        return total;
    }

    const V = zev.Fixed(f32, 1024);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        acc0 = acc0.add(V.load(a[i..]).mul(V.load(b[i..])));
        acc1 = acc1.add(V.load(a[i + V.lane_count ..]).mul(V.load(b[i + V.lane_count ..])));
        acc2 = acc2.add(V.load(a[i + 2 * V.lane_count ..]).mul(V.load(b[i + 2 * V.lane_count ..])));
        acc3 = acc3.add(V.load(a[i + 3 * V.lane_count ..]).mul(V.load(b[i + 3 * V.lane_count ..])));
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.add(V.load(a[i..]).mul(V.load(b[i..])));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total += a[i] * b[i];
    }
    return total;
}

noinline fn zevF32MaskedDotSum(a: []const f32, b: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        const a0 = V.load(a[i..]).max(zero);
        acc0 = acc0.add(a0.mul(V.load(b[i..])));
        const a1 = V.load(a[i + V.lane_count ..]).max(zero);
        acc1 = acc1.add(a1.mul(V.load(b[i + V.lane_count ..])));
        const a2 = V.load(a[i + V.lane_count * 2 ..]).max(zero);
        acc2 = acc2.add(a2.mul(V.load(b[i + V.lane_count * 2 ..])));
        const a3 = V.load(a[i + V.lane_count * 3 ..]).max(zero);
        acc3 = acc3.add(a3.mul(V.load(b[i + V.lane_count * 3 ..])));
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).max(zero);
        acc = acc.add(av.mul(V.load(b[i..])));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) total += a[i] * b[i];
    }
    return total;
}

noinline fn zevF32SquareSum(data: []const f32) f32 {
    if (data.len < 8192) {
        const V = zev.Native(f32);
        var acc0 = V.zero();
        var acc1 = V.zero();
        var acc2 = V.zero();
        var acc3 = V.zero();
        var i: usize = 0;
        while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
            const v0 = V.load(data[i..]);
            acc0 = acc0.add(v0.mul(v0));
            const v1 = V.load(data[i + V.lane_count ..]);
            acc1 = acc1.add(v1.mul(v1));
            const v2 = V.load(data[i + V.lane_count * 2 ..]);
            acc2 = acc2.add(v2.mul(v2));
            const v3 = V.load(data[i + V.lane_count * 3 ..]);
            acc3 = acc3.add(v3.mul(v3));
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            acc = acc.add(v.mul(v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += data[i] * data[i];
        }
        return total;
    }

    const V = zev.Fixed(f32, 1024);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var i: usize = 0;
    while (i + 4 * V.lane_count <= data.len) : (i += 4 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(v0.mul(v0));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(v1.mul(v1));
        const v2 = V.load(data[i + 2 * V.lane_count ..]);
        acc2 = acc2.add(v2.mul(v2));
        const v3 = V.load(data[i + 3 * V.lane_count ..]);
        acc3 = acc3.add(v3.mul(v3));
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(v.mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i] * data[i];
    }
    return total;
}

noinline fn zevF32CubeSum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    if (data.len < 8192) {
        var acc = V.zero();
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            acc = acc.add(v.mul(v).mul(v));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            total += data[i] * data[i] * data[i];
        }
        return total;
    }

    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        acc0 = acc0.add(v0.mul(v0).mul(v0));
        const v1 = V.load(data[i + V.lane_count ..]);
        acc1 = acc1.add(v1.mul(v1).mul(v1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(v.mul(v).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i] * data[i] * data[i];
    }
    return total;
}

noinline fn zevF32PositiveCubeSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).max(zero);
            const selected = v.mul(v).mul(v);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        acc = acc.add(v.mul(v).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) total += data[i] * data[i] * data[i];
    }
    return total;
}

noinline fn zevF32NegativeCubeSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).min(zero);
            const selected = v.mul(v).mul(v);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).min(zero);
        acc = acc.add(v.mul(v).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += data[i] * data[i] * data[i];
    }
    return total;
}

noinline fn zevF32QuarticSum(data: []const f32) f32 {
    if (data.len < 8192) {
        const V = zev.Native(f32);
        var acc0 = V.zero();
        var acc1 = V.zero();
        var acc2 = V.zero();
        var acc3 = V.zero();
        var i: usize = 0;
        while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
            const v0 = V.load(data[i..]);
            const squared0 = v0.mul(v0);
            acc0 = acc0.add(squared0.mul(squared0));
            const v1 = V.load(data[i + V.lane_count ..]);
            const squared1 = v1.mul(v1);
            acc1 = acc1.add(squared1.mul(squared1));
            const v2 = V.load(data[i + V.lane_count * 2 ..]);
            const squared2 = v2.mul(v2);
            acc2 = acc2.add(squared2.mul(squared2));
            const v3 = V.load(data[i + V.lane_count * 3 ..]);
            const squared3 = v3.mul(v3);
            acc3 = acc3.add(squared3.mul(squared3));
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            const squared = v.mul(v);
            acc = acc.add(squared.mul(squared));
        }
        var total = acc.reduceAdd();
        while (i < data.len) : (i += 1) {
            const squared = data[i] * data[i];
            total += squared * squared;
        }
        return total;
    }

    const V = zev.Fixed(f32, 1024);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const v0 = V.load(data[i..]);
        const squared0 = v0.mul(v0);
        acc0 = acc0.add(squared0.mul(squared0));
        const v1 = V.load(data[i + V.lane_count ..]);
        const squared1 = v1.mul(v1);
        acc1 = acc1.add(squared1.mul(squared1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        total += squared * squared;
    }
    return total;
}

noinline fn zevF32PositiveQuarticSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).max(zero);
            const squared = v.mul(v);
            const selected = squared.mul(squared);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared;
        }
    }
    return total;
}

noinline fn zevF32NegativeQuarticSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).min(zero);
            const squared = v.mul(v);
            const selected = squared.mul(squared);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).min(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared;
        }
    }
    return total;
}

noinline fn zevF32QuinticSum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        total += squared * squared * data[i];
    }
    return total;
}

noinline fn zevF32PositiveQuinticSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var acc4 = zero;
    var acc5 = zero;
    var acc6 = zero;
    var acc7 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 8 <= data.len) : (i += V.lane_count * 8) {
        inline for (0..8) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]).max(zero);
            const squared = v.mul(v);
            const selected = squared.mul(squared).mul(v);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                4 => acc4 = acc4.add(selected),
                5 => acc5 = acc5.add(selected),
                6 => acc6 = acc6.add(selected),
                7 => acc7 = acc7.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3).add(acc4).add(acc5).add(acc6).add(acc7);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]).max(zero);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) {
            const squared = data[i] * data[i];
            total += squared * squared * data[i];
        }
    }
    return total;
}

noinline fn zevF32SexticSum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        acc = acc.add(squared.mul(squared).mul(squared));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        total += squared * squared * squared;
    }
    return total;
}

noinline fn zevF32OcticSum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const squared = v.mul(v);
        const quartic = squared.mul(squared);
        acc = acc.add(quartic.mul(quartic));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        const squared = data[i] * data[i];
        const quartic = squared * squared;
        total += quartic * quartic;
    }
    return total;
}

noinline fn zevF32MaskedSquareSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]);
            const selected = V.blend(v.gt(zero), v.mul(v), zero);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.gt(zero), v.mul(v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] > 0.0) total += data[i] * data[i];
    }
    return total;
}

noinline fn zevF32NegativeSquareSum(data: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= data.len) : (i += V.lane_count * 4) {
        inline for (0..4) |chunk| {
            const j = i + chunk * V.lane_count;
            const v = V.load(data[j..]);
            const selected = V.blend(v.lt(zero), v.mul(v), zero);
            switch (chunk) {
                0 => acc0 = acc0.add(selected),
                1 => acc1 = acc1.add(selected),
                2 => acc2 = acc2.add(selected),
                3 => acc3 = acc3.add(selected),
                else => unreachable,
            }
        }
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.mul(v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0.0) total += data[i] * data[i];
    }
    return total;
}

noinline fn zevF32SquaredDistanceSum(a: []const f32, b: []const f32) f32 {
    if (a.len < 8192) {
        const V = zev.Native(f32);
        var acc0 = V.zero();
        var acc1 = V.zero();
        var acc2 = V.zero();
        var acc3 = V.zero();
        var i: usize = 0;
        while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
            const d0 = V.load(a[i..]).sub(V.load(b[i..]));
            acc0 = acc0.add(d0.mul(d0));
            const d1 = V.load(a[i + V.lane_count ..]).sub(V.load(b[i + V.lane_count ..]));
            acc1 = acc1.add(d1.mul(d1));
            const d2 = V.load(a[i + V.lane_count * 2 ..]).sub(V.load(b[i + V.lane_count * 2 ..]));
            acc2 = acc2.add(d2.mul(d2));
            const d3 = V.load(a[i + V.lane_count * 3 ..]).sub(V.load(b[i + V.lane_count * 3 ..]));
            acc3 = acc3.add(d3.mul(d3));
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const diff = V.load(a[i..]).sub(V.load(b[i..]));
            acc = acc.add(diff.mul(diff));
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
        return total;
    }

    const V = zev.Fixed(f32, 1024);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const d0 = V.load(a[i..]).sub(V.load(b[i..]));
        acc0 = acc0.add(d0.mul(d0));
        const d1 = V.load(a[i + V.lane_count ..]).sub(V.load(b[i + V.lane_count ..]));
        acc1 = acc1.add(d1.mul(d1));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const diff = V.load(a[i..]).sub(V.load(b[i..]));
        acc = acc.add(diff.mul(diff));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        const diff = a[i] - b[i];
        total += diff * diff;
    }
    return total;
}

noinline fn zevF32MaskedSquaredDistanceSum(a: []const f32, b: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..]));
        acc0 = acc0.add(V.blend(a0.gt(zero), d0.mul(d0), zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..]));
        acc1 = acc1.add(V.blend(a1.gt(zero), d1.mul(d1), zero));
        const a2 = V.load(a[i + V.lane_count * 2 ..]);
        const d2 = a2.sub(V.load(b[i + V.lane_count * 2 ..]));
        acc2 = acc2.add(V.blend(a2.gt(zero), d2.mul(d2), zero));
        const a3 = V.load(a[i + V.lane_count * 3 ..]);
        const d3 = a3.sub(V.load(b[i + V.lane_count * 3 ..]));
        acc3 = acc3.add(V.blend(a3.gt(zero), d3.mul(d3), zero));
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..]));
        const squared = diff.mul(diff);
        acc = acc.add(V.blend(av.gt(zero), squared, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
    }
    return total;
}

noinline fn zevF32NegativeSquaredDistanceSum(a: []const f32, b: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    if (a.len >= 8192) {
        var acc0 = zero;
        var acc1 = zero;
        var acc2 = zero;
        var i: usize = 0;
        while (i + V.lane_count * 3 <= a.len) : (i += V.lane_count * 3) {
            const a0 = V.load(a[i..]);
            const d0 = a0.sub(V.load(b[i..]));
            acc0 = acc0.add(V.blend(a0.lt(zero), d0.mul(d0), zero));
            const a1 = V.load(a[i + V.lane_count ..]);
            const d1 = a1.sub(V.load(b[i + V.lane_count ..]));
            acc1 = acc1.add(V.blend(a1.lt(zero), d1.mul(d1), zero));
            const a2 = V.load(a[i + V.lane_count * 2 ..]);
            const d2 = a2.sub(V.load(b[i + V.lane_count * 2 ..]));
            acc2 = acc2.add(V.blend(a2.lt(zero), d2.mul(d2), zero));
        }
        var acc = acc0.add(acc1).add(acc2);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const av = V.load(a[i..]);
            const diff = av.sub(V.load(b[i..]));
            const squared = diff.mul(diff);
            acc = acc.add(V.blend(av.lt(zero), squared, zero));
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            if (a[i] < 0.0) {
                const diff = a[i] - b[i];
                total += diff * diff;
            }
        }
        return total;
    }

    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..]));
        acc0 = acc0.add(V.blend(a0.lt(zero), d0.mul(d0), zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..]));
        acc1 = acc1.add(V.blend(a1.lt(zero), d1.mul(d1), zero));
        const a2 = V.load(a[i + V.lane_count * 2 ..]);
        const d2 = a2.sub(V.load(b[i + V.lane_count * 2 ..]));
        acc2 = acc2.add(V.blend(a2.lt(zero), d2.mul(d2), zero));
        const a3 = V.load(a[i + V.lane_count * 3 ..]);
        const d3 = a3.sub(V.load(b[i + V.lane_count * 3 ..]));
        acc3 = acc3.add(V.blend(a3.lt(zero), d3.mul(d3), zero));
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..]));
        const squared = diff.mul(diff);
        acc = acc.add(V.blend(av.lt(zero), squared, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0.0) {
            const diff = a[i] - b[i];
            total += diff * diff;
        }
    }
    return total;
}

noinline fn zevF32L1DistanceSum(a: []const f32, b: []const f32) f32 {
    if (a.len < 8192) {
        const V = zev.Native(f32);
        var acc0 = V.zero();
        var acc1 = V.zero();
        var acc2 = V.zero();
        var acc3 = V.zero();
        var i: usize = 0;
        while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
            acc0 = acc0.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
            acc1 = acc1.add(V.load(a[i + V.lane_count ..]).sub(V.load(b[i + V.lane_count ..])).abs());
            acc2 = acc2.add(V.load(a[i + V.lane_count * 2 ..]).sub(V.load(b[i + V.lane_count * 2 ..])).abs());
            acc3 = acc3.add(V.load(a[i + V.lane_count * 3 ..]).sub(V.load(b[i + V.lane_count * 3 ..])).abs());
        }
        var acc = acc0.add(acc1).add(acc2).add(acc3);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            acc = acc.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            total += @abs(a[i] - b[i]);
        }
        return total;
    }

    const V = zev.Fixed(f32, 1024);
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        acc0 = acc0.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
        acc1 = acc1.add(V.load(a[i + V.lane_count ..]).sub(V.load(b[i + V.lane_count ..])).abs());
        acc2 = acc2.add(V.load(a[i + 2 * V.lane_count ..]).sub(V.load(b[i + 2 * V.lane_count ..])).abs());
        acc3 = acc3.add(V.load(a[i + 3 * V.lane_count ..]).sub(V.load(b[i + 3 * V.lane_count ..])).abs());
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total += @abs(a[i] - b[i]);
    }
    return total;
}

noinline fn zevF32MaskedL1DistanceSum(a: []const f32, b: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var acc2 = zero;
    var acc3 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..])).abs();
        acc0 = acc0.add(V.blend(a0.gt(zero), d0, zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..])).abs();
        acc1 = acc1.add(V.blend(a1.gt(zero), d1, zero));
        const a2 = V.load(a[i + V.lane_count * 2 ..]);
        const d2 = a2.sub(V.load(b[i + V.lane_count * 2 ..])).abs();
        acc2 = acc2.add(V.blend(a2.gt(zero), d2, zero));
        const a3 = V.load(a[i + V.lane_count * 3 ..]);
        const d3 = a3.sub(V.load(b[i + V.lane_count * 3 ..])).abs();
        acc3 = acc3.add(V.blend(a3.gt(zero), d3, zero));
    }
    var acc = acc0.add(acc1).add(acc2).add(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..])).abs();
        acc = acc.add(V.blend(av.gt(zero), diff, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) total += @abs(a[i] - b[i]);
    }
    return total;
}

noinline fn zevF32MaskedL1DistanceSumFixed1024(a: []const f32, b: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..])).abs();
        acc0 = acc0.add(V.blend(a0.gt(zero), d0, zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..])).abs();
        acc1 = acc1.add(V.blend(a1.gt(zero), d1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..])).abs();
        acc = acc.add(V.blend(av.gt(zero), diff, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) total += @abs(a[i] - b[i]);
    }
    return total;
}

noinline fn zevF32NegativeL1DistanceSum(a: []const f32, b: []const f32) f32 {
    if (a.len >= 2048) {
        const V = zev.Fixed(f32, 1024);
        const zero = V.zero();
        var acc0 = zero;
        var acc1 = zero;
        var i: usize = 0;
        while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
            const a0 = V.load(a[i..]);
            const d0 = a0.sub(V.load(b[i..])).abs();
            acc0 = acc0.add(V.blend(a0.lt(zero), d0, zero));
            const a1 = V.load(a[i + V.lane_count ..]);
            const d1 = a1.sub(V.load(b[i + V.lane_count ..])).abs();
            acc1 = acc1.add(V.blend(a1.lt(zero), d1, zero));
        }
        var acc = acc0.add(acc1);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const av = V.load(a[i..]);
            const diff = av.sub(V.load(b[i..])).abs();
            acc = acc.add(V.blend(av.lt(zero), diff, zero));
        }
        var total = acc.reduceAdd();
        while (i < a.len) : (i += 1) {
            if (a[i] < 0.0) total += @abs(a[i] - b[i]);
        }
        return total;
    }

    const V = zev.Native(f32);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + V.lane_count * 2 <= a.len) : (i += V.lane_count * 2) {
        const a0 = V.load(a[i..]);
        const d0 = a0.sub(V.load(b[i..])).abs();
        acc0 = acc0.add(V.blend(a0.lt(zero), d0, zero));
        const a1 = V.load(a[i + V.lane_count ..]);
        const d1 = a1.sub(V.load(b[i + V.lane_count ..])).abs();
        acc1 = acc1.add(V.blend(a1.lt(zero), d1, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const diff = av.sub(V.load(b[i..])).abs();
        acc = acc.add(V.blend(av.lt(zero), diff, zero));
    }
    var total = acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0.0) total += @abs(a[i] - b[i]);
    }
    return total;
}

noinline fn zevF32CosineSimilarity(a: []const f32, b: []const f32) f32 {
    const V = zev.Native(f32);
    var dot_acc0 = V.zero();
    var dot_acc1 = V.zero();
    var dot_acc2 = V.zero();
    var dot_acc3 = V.zero();
    var a2_acc0 = V.zero();
    var a2_acc1 = V.zero();
    var a2_acc2 = V.zero();
    var a2_acc3 = V.zero();
    var b2_acc0 = V.zero();
    var b2_acc1 = V.zero();
    var b2_acc2 = V.zero();
    var b2_acc3 = V.zero();
    var i: usize = 0;
    while (i + V.lane_count * 4 <= a.len) : (i += V.lane_count * 4) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + V.lane_count * 2 ..]);
        const b2 = V.load(b[i + V.lane_count * 2 ..]);
        const a3 = V.load(a[i + V.lane_count * 3 ..]);
        const b3 = V.load(b[i + V.lane_count * 3 ..]);
        dot_acc0 = dot_acc0.add(a0.mul(b0));
        a2_acc0 = a2_acc0.add(a0.mul(a0));
        b2_acc0 = b2_acc0.add(b0.mul(b0));
        dot_acc1 = dot_acc1.add(a1.mul(b1));
        a2_acc1 = a2_acc1.add(a1.mul(a1));
        b2_acc1 = b2_acc1.add(b1.mul(b1));
        dot_acc2 = dot_acc2.add(a2.mul(b2));
        a2_acc2 = a2_acc2.add(a2.mul(a2));
        b2_acc2 = b2_acc2.add(b2.mul(b2));
        dot_acc3 = dot_acc3.add(a3.mul(b3));
        a2_acc3 = a2_acc3.add(a3.mul(a3));
        b2_acc3 = b2_acc3.add(b3.mul(b3));
    }
    var dot_acc = dot_acc0.add(dot_acc1).add(dot_acc2).add(dot_acc3);
    var a2_acc = a2_acc0.add(a2_acc1).add(a2_acc2).add(a2_acc3);
    var b2_acc = b2_acc0.add(b2_acc1).add(b2_acc2).add(b2_acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        dot_acc = dot_acc.add(av.mul(bv));
        a2_acc = a2_acc.add(av.mul(av));
        b2_acc = b2_acc.add(bv.mul(bv));
    }
    var dot_total = dot_acc.reduceAdd();
    var a2_total = a2_acc.reduceAdd();
    var b2_total = b2_acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        dot_total += a[i] * b[i];
        a2_total += a[i] * a[i];
        b2_total += b[i] * b[i];
    }
    if (a.len >= 2048) {
        return dot_total * (1.0 / @sqrt(a2_total * b2_total));
    }
    return dot_total / @sqrt(a2_total * b2_total);
}

noinline fn zevF32MaskedCosineSimilarity(a: []const f32, b: []const f32) f32 {
    const V = zev.Native(f32);
    const zero = V.zero();
    var dot_acc0 = zero;
    var dot_acc1 = zero;
    var a2_acc0 = zero;
    var a2_acc1 = zero;
    var b2_acc0 = zero;
    var b2_acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const mask0 = a0.gt(zero);
        const selected_a0 = V.blend(mask0, a0, zero);
        const selected_b0 = V.blend(mask0, b0, zero);
        dot_acc0 = dot_acc0.add(selected_a0.mul(selected_b0));
        a2_acc0 = a2_acc0.add(selected_a0.mul(selected_a0));
        b2_acc0 = b2_acc0.add(selected_b0.mul(selected_b0));

        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const mask1 = a1.gt(zero);
        const selected_a1 = V.blend(mask1, a1, zero);
        const selected_b1 = V.blend(mask1, b1, zero);
        dot_acc1 = dot_acc1.add(selected_a1.mul(selected_b1));
        a2_acc1 = a2_acc1.add(selected_a1.mul(selected_a1));
        b2_acc1 = b2_acc1.add(selected_b1.mul(selected_b1));
    }
    var dot_acc = dot_acc0.add(dot_acc1);
    var a2_acc = a2_acc0.add(a2_acc1);
    var b2_acc = b2_acc0.add(b2_acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.gt(zero);
        const selected_a = V.blend(mask, av, zero);
        const selected_b = V.blend(mask, bv, zero);
        dot_acc = dot_acc.add(selected_a.mul(selected_b));
        a2_acc = a2_acc.add(selected_a.mul(selected_a));
        b2_acc = b2_acc.add(selected_b.mul(selected_b));
    }
    var dot_total = dot_acc.reduceAdd();
    var a2_total = a2_acc.reduceAdd();
    var b2_total = b2_acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0.0) {
            dot_total += a[i] * b[i];
            a2_total += a[i] * a[i];
            b2_total += b[i] * b[i];
        }
    }
    return dot_total / @sqrt(a2_total * b2_total);
}

inline fn zevF32ComplexMulAbs2Sum(ar: []const f32, ai: []const f32, br: []const f32, bi: []const f32) f32 {
    const C = zev.ComplexVec(f32, zev.lanesForBits(f32, 1024));
    var acc = C.Part.zero();
    var i: usize = 0;
    while (i + C.lane_count <= ar.len) : (i += C.lane_count) {
        const a = C.init(C.Part.load(ar[i..]), C.Part.load(ai[i..]));
        const b = C.init(C.Part.load(br[i..]), C.Part.load(bi[i..]));
        acc = acc.add(a.mul(b).abs2());
    }
    var total = acc.reduceAdd();
    while (i < ar.len) : (i += 1) {
        const re = ar[i] * br[i] - ai[i] * bi[i];
        const im = ar[i] * bi[i] + ai[i] * br[i];
        total += re * re + im * im;
    }
    return total;
}

inline fn zevF64ComplexMulAbs2Sum(ar: []const f64, ai: []const f64, br: []const f64, bi: []const f64) f64 {
    const C = zev.ComplexVec(f64, zev.lanesForBits(f64, 1024));
    var acc = C.Part.zero();
    var i: usize = 0;
    while (i + C.lane_count <= ar.len) : (i += C.lane_count) {
        const a = C.init(C.Part.load(ar[i..]), C.Part.load(ai[i..]));
        const b = C.init(C.Part.load(br[i..]), C.Part.load(bi[i..]));
        acc = acc.add(a.mul(b).abs2());
    }
    var total = acc.reduceAdd();
    while (i < ar.len) : (i += 1) {
        const re = ar[i] * br[i] - ai[i] * bi[i];
        const im = ar[i] * bi[i] + ai[i] * br[i];
        total += re * re + im * im;
    }
    return total;
}

noinline fn zevF32ReverseChecksum(data: []const f32) f32 {
    const V = zev.Fixed(f32, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).reverse());
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevF64ReverseChecksum(data: []const f64) f64 {
    const V = zev.Fixed(f64, 1024);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).reverse());
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevI8ReverseChecksum(data: []const i8) i64 {
    const V = zev.Native(i8);
    var total: i64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        total += V.load(data[i..]).reverse().reduceAdd();
    }
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevI8MinmaxSum(data: []const i8) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i8, 1024);
    var i: usize = 0;
    var min_v: V = undefined;
    var max_v: V = undefined;
    if (V.lane_count <= data.len) {
        const first = V.load(data[0..]);
        min_v = first;
        max_v = first;
        i = V.lane_count;
    } else {
        min_v = V.splat(data[0]);
        max_v = min_v;
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(i64, min_value) + @as(i64, max_value);
}

noinline fn zevI8MaskedMinmaxSum(data: []const i8) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i8, 1024);
    const zero = V.zero();
    const min_sentinel = V.splat(std.math.maxInt(i8));
    const max_sentinel = V.splat(std.math.minInt(i8));
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(zero);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(i8)) return 0;
    return @as(i64, min_value) + @as(i64, max_value);
}

noinline fn zevI8ClampSum(data: []const i8, lo: i8, hi: i8) i64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const max_abs: usize = @intCast(@max(@abs(lo), @abs(hi)));
    const flush_chunks = @max(@as(usize, 1), std.math.maxInt(i8) / @max(@as(usize, 1), max_abs));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @as(i64, acc.reduceAddAs(i16));
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += @as(i64, acc.reduceAddAs(i16));
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevI8MaskedClampSum(data: []const i8, lo: i8, hi: i8) i64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = zero;
    var chunks_since_flush: usize = 0;
    const max_abs: usize = @intCast(@max(@abs(lo), @abs(hi)));
    const flush_chunks = @max(@as(usize, 1), std.math.maxInt(i8) / @max(@as(usize, 1), max_abs));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @as(i64, acc.reduceAddAs(i16));
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += @as(i64, acc.reduceAddAs(i16));
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevI8AbsSum(data: []const i8) i64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i8) / 4;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).abs());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @as(i64, acc.reduceAddAs(i16));
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += @as(i64, acc.reduceAddAs(i16));
    while (i < data.len) : (i += 1) {
        total += if (data[i] < 0) -@as(i64, data[i]) else @as(i64, data[i]);
    }
    return total;
}

noinline fn zevI8MaskedAbsSum(data: []const i8) i64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = zero;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i8) / 4;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.abs(), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @as(i64, acc.reduceAddAs(i16));
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += @as(i64, acc.reduceAddAs(i16));
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += -@as(i64, data[i]);
    }
    return total;
}

noinline fn zevI8FilterSum(data: []const i8, threshold: i8) i64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = zero;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i8) / 4;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @as(i64, acc.reduceAddAs(i16));
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += @as(i64, acc.reduceAddAs(i16));
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

noinline fn zevI8AbsdiffSum(a: []const i8, b: []const i8) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i8) / 7;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.add(V.load(a[i..]).sub(V.load(b[i..])).abs());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @intCast(acc.reduceAddAs(i16));
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += @intCast(acc.reduceAddAs(i16));
    while (i < a.len) : (i += 1) {
        const diff = @as(i16, a[i]) - @as(i16, b[i]);
        total += @intCast(if (diff < 0) -diff else diff);
    }
    return total;
}

noinline fn zevI8MaskedAbsdiffSum(a: []const i8, b: []const i8) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i8, 1024);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = zero;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i8) / 7;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.gt(zero).bitAnd(bv.gt(zero));
        acc = acc.add(V.blend(mask, av.sub(bv).abs(), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += @intCast(acc.reduceAddAs(i16));
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += @intCast(acc.reduceAddAs(i16));
    while (i < a.len) : (i += 1) {
        if (a[i] > 0 and b[i] > 0) {
            const diff = @as(i16, a[i]) - @as(i16, b[i]);
            total += @intCast(if (diff < 0) -diff else diff);
        }
    }
    return total;
}

inline fn zevI8CountEq(data: []const i8, value: i8) u64 {
    return zev.Fixed(i8, 1024).countSliceEq(data, value);
}

inline fn zevI8CountNe(data: []const i8, value: i8) u64 {
    return zev.Fixed(i8, 1024).countSliceNe(data, value);
}

inline fn zevI8CountLt(data: []const i8, threshold: i8) u64 {
    return zev.Fixed(i8, 1024).countSliceLt(data, threshold);
}

inline fn zevI8CountGt(data: []const i8, threshold: i8) u64 {
    return zev.Fixed(i8, 1024).countSliceGt(data, threshold);
}

inline fn zevI8CountLe(data: []const i8, threshold: i8) u64 {
    return zev.Fixed(i8, 1024).countSliceLe(data, threshold);
}

inline fn zevI8CountGe(data: []const i8, threshold: i8) u64 {
    return zev.Fixed(i8, 1024).countSliceGe(data, threshold);
}

inline fn zevI8CountRange(data: []const i8, lo: i8, hi: i8) u64 {
    const V = zev.Fixed(i8, 2048);
    const U = zev.Fixed(u8, 2048);
    const offset_v = V.splat(0 -% lo);
    const width_minus_one_v = U.splat(@intCast(hi -% lo -% 1));
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const a = V.load(data[i..]).addWrap(offset_v).bitCast(u8).le(width_minus_one_v).count();
        const b = V.load(data[i + V.lane_count ..]).addWrap(offset_v).bitCast(u8).le(width_minus_one_v).count();
        total += a + b;
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        total += V.load(data[i..]).addWrap(offset_v).bitCast(u8).le(width_minus_one_v).count();
    }
    while (i < data.len) : (i += 1) {
        total += @intFromBool(data[i] >= lo and data[i] < hi);
    }
    return total;
}

inline fn zevI8CountClosedRange(data: []const i8, lo: i8, hi: i8) u64 {
    if (lo == 0 and hi == 0) return zevI8CountEq(data, 0);
    return zev.Fixed(i8, 1024).countSliceInClosedRange(data, lo, hi);
}

fn zevI16AbsdiffScalar(a: []const i16, b: []const i16) u64 {
    var total: u64 = 0;
    for (a, b) |av, bv| {
        const diff = @as(i32, av) - @as(i32, bv);
        total += @intCast(if (diff < 0) -diff else diff);
    }
    return total;
}

inline fn zevI16AbsdiffVectorSum(comptime V: type, a: []const i16, b: []const i16) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        total += @intCast(V.load(a[i..]).sub(V.load(b[i..])).abs().reduceAdd());
    }
    while (i < a.len) : (i += 1) {
        const diff = @as(i32, a[i]) - @as(i32, b[i]);
        total += @intCast(if (diff < 0) -diff else diff);
    }
    return total;
}

fn zevI16AbsdiffNative(a: []const i16, b: []const i16) u64 {
    return zevI16AbsdiffVectorSum(zev.Native(i16), a, b);
}

fn zevI16AbsdiffWide(a: []const i16, b: []const i16) u64 {
    return zevI16AbsdiffVectorSum(zev.Fixed(i16, 1024), a, b);
}

fn i16BothPositive(a: i16, b: i16) bool {
    return a > 0 and b > 0;
}

noinline fn zevI16MaskedAbsdiffSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const zero = V.zero();
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.gt(zero).bitAnd(bv.gt(zero));
        const diff = av.sub(bv).abs();
        total += @intCast(V.blend(mask, diff, zero).reduceAdd());
    }
    while (i < a.len) : (i += 1) {
        if (i16BothPositive(a[i], b[i])) {
            const diff = @as(i32, a[i]) - @as(i32, b[i]);
            total += @intCast(if (diff < 0) -diff else diff);
        }
    }
    return total;
}

noinline fn zevI16AbsSum(data: []const i16) i64 {
    const V = zev.Fixed(i16, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i16) / 64;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).abs());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        total += if (data[i] < 0) -@as(i64, data[i]) else @as(i64, data[i]);
    }
    return total;
}

noinline fn zevI16MaskedAbsSum(data: []const i16) i64 {
    const V = zev.Fixed(i16, 1024);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = zero;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i16) / 64;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.abs(), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += -@as(i64, data[i]);
    }
    return total;
}

noinline fn zevI16FilterSum(data: []const i16, threshold: i16) i64 {
    const V = zev.Fixed(i16, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = zero;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i16) / 64;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

noinline fn zevI16ClampSum(data: []const i16, lo: i16, hi: i16) i64 {
    const V = zev.Fixed(i16, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const max_abs: usize = @intCast(@max(@abs(lo), @abs(hi)));
    const flush_chunks = @max(@as(usize, 1), std.math.maxInt(i16) / @max(@as(usize, 1), max_abs));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevI16MaskedClampSum(data: []const i16, lo: i16, hi: i16) i64 {
    const V = zev.Fixed(i16, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const max_abs: usize = @intCast(@max(@abs(lo), @abs(hi)));
    const flush_chunks = @max(@as(usize, 1), std.math.maxInt(i16) / @max(@as(usize, 1), max_abs));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

fn zevI16AbsdiffAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(I16AbsdiffFn) {
    const Registry = zev.DispatchRegistry(I16AbsdiffFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevI16AbsdiffScalar },
            .native = .{ .name = "native", .function = zevI16AbsdiffNative },
            .wide = .{ .name = "wide", .function = zevI16AbsdiffWide },
        },
        .features = features,
    };
}

noinline fn zevI16CountNegative(data: []const i16) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).bitCast(u16).bitShiftRight(15));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        total += @as(u64, @intCast(@as(u16, @bitCast(data[i])) >> 15));
    }
    return total;
}

inline fn zevI16CountLt(data: []const i16, threshold: i16) u64 {
    if (threshold == 0) return zevI16CountNegative(data);
    return zev.Fixed(i16, 1024).countSliceLt(data, threshold);
}

inline fn zevI16CountEq(data: []const i16, value: i16) u64 {
    return zev.Fixed(i16, 1024).countSliceEq(data, value);
}

inline fn zevI16CountNe(data: []const i16, value: i16) u64 {
    return zev.Fixed(i16, 1024).countSliceNe(data, value);
}

inline fn zevI16CountGt(data: []const i16, threshold: i16) u64 {
    return zev.Fixed(i16, 1024).countSliceGt(data, threshold);
}

inline fn zevI16CountLe(data: []const i16, threshold: i16) u64 {
    return zev.Fixed(i16, 1024).countSliceLe(data, threshold);
}

inline fn zevI16CountGe(data: []const i16, threshold: i16) u64 {
    if (threshold == 0) return @as(u64, @intCast(data.len)) - zevI16CountNegative(data);
    return zev.Fixed(i16, 1024).countSliceGe(data, threshold);
}

inline fn zevI16CountRange(data: []const i16, lo: i16, hi: i16) u64 {
    if (lo == 0 and hi == 1) return zevI16CountEq(data, 0);
    return zev.Fixed(i16, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevI16CountClosedRange(data: []const i16, lo: i16, hi: i16) u64 {
    if (lo == 0 and hi == 0) return zevI16CountEq(data, 0);
    return zev.Fixed(i16, 1024).countSliceInClosedRange(data, lo, hi);
}

noinline fn zevI16ReverseChecksum(data: []const i16) i64 {
    const V = zev.Fixed(i16, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = std.math.maxInt(i16) / 64;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).reverse());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevI16MinmaxSum(data: []const i16) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i16, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(i64, min_value) + @as(i64, max_value);
}

noinline fn zevI16MaskedMinmaxSum(data: []const i16) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i16, 1024);
    const zero = V.zero();
    const min_sentinel = V.splat(std.math.maxInt(i16));
    const max_sentinel = V.splat(std.math.minInt(i16));
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(zero);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(i16)) return 0;
    return @as(i64, min_value) + @as(i64, max_value);
}

inline fn zevI16PopcountSum(data: []const i16) u64 {
    return zevU16PopcountSum(std.mem.bytesAsSlice(u16, std.mem.sliceAsBytes(data)));
}

noinline fn zevI16BitmixSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    const bit_mask = U.splat(0x07ff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const mixed = V.load(a[i..]).bitXor(V.load(b[i..])).bitCast(u16).bitAnd(bit_mask);
        acc = acc.add(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += (@as(u16, @bitCast(a[i])) ^ @as(u16, @bitCast(b[i]))) & 0x07ff;
    }
    return total;
}

noinline fn zevI16ShiftmixSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    const bit_mask = U.splat(0x07ff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u16);
        const bv = V.load(b[i..]).bitCast(u16);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.add(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += ((@as(u16, @bitCast(a[i])) << 3) ^ (@as(u16, @bitCast(b[i])) >> 5)) & 0x07ff;
    }
    return total;
}

noinline fn zevI16RotmixSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    const bit_mask = U.splat(0x07ff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u16);
        const bv = V.load(b[i..]).bitCast(u16);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.add(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += (std.math.rotl(u16, @as(u16, @bitCast(a[i])), 5) ^ std.math.rotr(u16, @as(u16, @bitCast(b[i])), 7)) & 0x07ff;
    }
    return total;
}

noinline fn zevI16MaskedBitmixSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    const bit_mask = U.splat(0x07ff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(zero_i).bitAnd(bv.lt(zero_i));
        const mixed = av.bitXor(bv).bitCast(u16).bitAnd(bit_mask);
        acc = acc.add(selected.select(u16, mixed, zero_u));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += (@as(u16, @bitCast(a[i])) ^ @as(u16, @bitCast(b[i]))) & 0x07ff;
        }
    }
    return total;
}

noinline fn zevI16MaskedRotmixSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    const bit_mask = U.splat(0x07ff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const ai = V.load(a[i..]);
        const bi = V.load(b[i..]);
        const selected = ai.lt(zero_i).bitAnd(bi.lt(zero_i));
        const av = ai.bitCast(u16);
        const bv = bi.bitCast(u16);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.add(selected.select(u16, mixed, zero_u));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += (std.math.rotl(u16, @as(u16, @bitCast(a[i])), 5) ^ std.math.rotr(u16, @as(u16, @bitCast(b[i])), 7)) & 0x07ff;
        }
    }
    return total;
}

noinline fn zevI16MaskedShiftmixSum(a: []const i16, b: []const i16) u64 {
    const V = zev.Fixed(i16, 1024);
    const U = zev.Fixed(u16, 1024);
    const bit_mask = U.splat(0x07ff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const ai = V.load(a[i..]);
        const bi = V.load(b[i..]);
        const selected = ai.lt(zero_i).bitAnd(bi.lt(zero_i));
        const av = ai.bitCast(u16);
        const bv = bi.bitCast(u16);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.add(selected.select(u16, mixed, zero_u));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += ((@as(u16, @bitCast(a[i])) << 3) ^ (@as(u16, @bitCast(b[i])) >> 5)) & 0x07ff;
        }
    }
    return total;
}

noinline fn zevU16AbsdiffSum(a: []const u16, b: []const u16) u64 {
    const V = zev.Fixed(u16, 1024);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 2047);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const diff = av.max(bv).sub(av.min(bv));
        acc = acc.add(diff);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += @max(a[i], b[i]) - @min(a[i], b[i]);
    }
    return total;
}

noinline fn zevU16AbsdiffSumLargeFixed2048(a: []const u16, b: []const u16) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(u16, 2048);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 2047);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const diff = av.max(bv).sub(av.min(bv));
        acc = acc.add(diff);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += @max(a[i], b[i]) - @min(a[i], b[i]);
    }
    return total;
}

noinline fn zevU16MaskedAbsdiffSum(a: []const u16, b: []const u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const threshold = V.splat(1024);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 2047);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.lt(threshold).bitAnd(bv.lt(threshold));
        const diff = av.max(bv).sub(av.min(bv));
        acc = acc.add(V.blend(mask, diff, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < 1024 and b[i] < 1024) total += @max(a[i], b[i]) - @min(a[i], b[i]);
    }
    return total;
}

noinline fn zevU16ClampSum(data: []const u16, lo: u16, hi: u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @max(@as(usize, 1), @as(usize, hi));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevU16MaskedClampSum(data: []const u16, lo: u16, hi: u16, threshold: u16) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(u16, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @max(@as(usize, 1), @as(usize, hi));
    var i: usize = 0;
    if (lo == 512 and hi == 1535 and threshold == 1024) {
        const high_mask = V.splat(0xfc00);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            const selected = v.bitAnd(high_mask).eq(zero);
            acc = acc.add(V.blend(selected, v.max(lo_v), zero));
            chunks_since_flush += 1;
            if (chunks_since_flush == flush_chunks) {
                total += acc.reduceAddAs(u64);
                acc = zero;
                chunks_since_flush = 0;
            }
        }
    } else {
        const threshold_v = V.splat(threshold);
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            const v = V.load(data[i..]);
            acc = acc.add(V.blend(v.lt(threshold_v), v.clamp(lo_v, hi_v), zero));
            chunks_since_flush += 1;
            if (chunks_since_flush == flush_chunks) {
                total += acc.reduceAddAs(u64);
                acc = zero;
                chunks_since_flush = 0;
            }
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevU16MinmaxSum(data: []const u16) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u16, 1024);
    var i: usize = 0;
    var min_v: V = undefined;
    var max_v: V = undefined;
    if (V.lane_count <= data.len) {
        const first = V.load(data[0..]);
        min_v = first;
        max_v = first;
        i = V.lane_count;
    } else {
        min_v = V.splat(data[0]);
        max_v = min_v;
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }

    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(u64, min_value) + @as(u64, max_value);
}

noinline fn zevU16MaskedMinmaxSum(data: []const u16, threshold: u16) u64 {
    if (data.len == 0) return 0;

    const V = zev.Native(u16);
    const threshold_v = V.splat(threshold);
    const min_sentinel = V.splat(std.math.maxInt(u16));
    const max_sentinel = V.zero();
    var min_v: V = undefined;
    var max_v: V = undefined;
    var i: usize = 0;
    if (V.lane_count <= data.len) {
        const first = V.load(data[0..]);
        const first_mask = first.lt(threshold_v);
        min_v = V.blend(first_mask, first, min_sentinel);
        max_v = V.blend(first_mask, first, max_sentinel);
        i = V.lane_count;
    } else {
        min_v = min_sentinel;
        max_v = max_sentinel;
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(threshold_v);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(u16)) return 0;
    return @as(u64, min_value) + @as(u64, max_value);
}

noinline fn zevU16BitmixSum(a: []const u16, b: []const u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const mask = V.splat(0x07ff);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const mixed = V.load(a[i..]).bitXor(V.load(b[i..])).bitAnd(mask);
        acc = acc.add(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += (a[i] ^ b[i]) & 0x07ff;
    }
    return total;
}

noinline fn zevU16MaskedBitmixSum(a: []const u16, b: []const u16, threshold: u16) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(u16, 1024);
    const bit_mask = V.splat(0x07ff);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    if (threshold == 1024) {
        const high_mask = V.splat(0xfc00);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const av = V.load(a[i..]);
            const bv = V.load(b[i..]);
            const selected = av.bitOr(bv).bitAnd(high_mask).eq(zero);
            const mixed = av.bitXor(bv).bitAnd(bit_mask);
            acc = acc.add(V.blend(selected, mixed, zero));
            chunks_since_flush += 1;
            if (chunks_since_flush == flush_chunks) {
                total += acc.reduceAddAs(u64);
                acc = zero;
                chunks_since_flush = 0;
            }
        }
    } else {
        const threshold_v = V.splat(threshold);
        while (i + V.lane_count <= a.len) : (i += V.lane_count) {
            const av = V.load(a[i..]);
            const bv = V.load(b[i..]);
            const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
            const mixed = av.bitXor(bv).bitAnd(bit_mask);
            acc = acc.add(V.blend(selected, mixed, zero));
            chunks_since_flush += 1;
            if (chunks_since_flush == flush_chunks) {
                total += acc.reduceAddAs(u64);
                acc = zero;
                chunks_since_flush = 0;
            }
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += (a[i] ^ b[i]) & 0x07ff;
    }
    return total;
}

noinline fn zevU16ShiftmixSum(a: []const u16, b: []const u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const bit_mask = V.splat(0x07ff);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.add(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x07ff;
    }
    return total;
}

noinline fn zevU16RotmixSum(a: []const u16, b: []const u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const bit_mask = V.splat(0x07ff);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.add(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += (std.math.rotl(u16, a[i], 5) ^ std.math.rotr(u16, b[i], 7)) & 0x07ff;
    }
    return total;
}

noinline fn zevU16MaskedRotmixSum(a: []const u16, b: []const u16, threshold: u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const bit_mask = V.splat(0x07ff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.add(V.blend(selected, mixed, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += (std.math.rotl(u16, a[i], 5) ^ std.math.rotr(u16, b[i], 7)) & 0x07ff;
    }
    return total;
}

noinline fn zevU16MaskedShiftmixSum(a: []const u16, b: []const u16, threshold: u16) u64 {
    const V = zev.Fixed(u16, 1024);
    const bit_mask = V.splat(0x07ff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 0x07ff);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.add(V.blend(selected, mixed, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x07ff;
    }
    return total;
}

inline fn zevU16PopcountSum(data: []const u16) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 256 <= data.len) : (i += 256) {
        inline for (0..64) |chunk_index| {
            const j = i + chunk_index * 4;
            const combined =
                @as(u64, data[j]) |
                (@as(u64, data[j + 1]) << 16) |
                (@as(u64, data[j + 2]) << 32) |
                (@as(u64, data[j + 3]) << 48);
            total += @popCount(combined);
        }
    }
    while (i + 3 < data.len) : (i += 4) {
        const combined =
            @as(u64, data[i]) |
            (@as(u64, data[i + 1]) << 16) |
            (@as(u64, data[i + 2]) << 32) |
            (@as(u64, data[i + 3]) << 48);
        total += @popCount(combined);
    }
    while (i < data.len) : (i += 1) {
        total += @popCount(data[i]);
    }
    return total;
}

inline fn zevU16CountLt(data: []const u16, threshold: u16) u64 {
    if (data.len >= 2048) return zev.Fixed(u16, 4096).countSliceLt(data, threshold);
    return zev.Fixed(u16, 2048).countSliceLt(data, threshold);
}

inline fn zevU16CountEq(data: []const u16, value: u16) u64 {
    return zev.Fixed(u16, 1024).countSliceEq(data, value);
}

inline fn zevU16CountNe(data: []const u16, value: u16) u64 {
    return zev.Fixed(u16, 1024).countSliceNe(data, value);
}

inline fn zevU16CountGt(data: []const u16, threshold: u16) u64 {
    if (data.len >= 2048) return zev.Fixed(u16, 4096).countSliceGt(data, threshold);
    return zev.Fixed(u16, 2048).countSliceGt(data, threshold);
}

inline fn zevU16CountLe(data: []const u16, threshold: u16) u64 {
    if (data.len >= 2048) return zev.Fixed(u16, 4096).countSliceLe(data, threshold);
    return zev.Fixed(u16, 2048).countSliceLe(data, threshold);
}

inline fn zevU16CountGe(data: []const u16, threshold: u16) u64 {
    if (data.len >= 2048) return zev.Fixed(u16, 4096).countSliceGe(data, threshold);
    return zev.Fixed(u16, 2048).countSliceGe(data, threshold);
}

inline fn zevU16CountRange(data: []const u16, lo: u16, hi: u16) u64 {
    if (data.len >= 2048) return zev.Fixed(u16, 2048).countSliceInRange(data, lo, hi);
    return zev.Fixed(u16, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevU16CountClosedRange(data: []const u16, lo: u16, hi: u16) u64 {
    if (data.len >= 2048) return zev.Fixed(u16, 2048).countSliceInClosedRange(data, lo, hi);
    return zev.Fixed(u16, 1024).countSliceInClosedRange(data, lo, hi);
}

noinline fn zevU16ReverseChecksum(data: []const u16) u64 {
    const V = zev.Fixed(u16, 1024);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, 2047);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).reverse());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevU16FilterSum(data: []const u16, threshold: u16) u64 {
    if (threshold == 0) return 0;
    const V = zev.Fixed(u16, 1024);
    const threshold_v = V.splat(threshold);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = std.math.maxInt(u16) / @as(usize, threshold - 1);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, V.zero()));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

noinline fn zevI32AbsdiffSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.add(V.load(a[i..]).absDiffAs(V.load(b[i..]), u32));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        const diff = @as(i64, a[i]) - @as(i64, b[i]);
        total += @intCast(if (diff < 0) -diff else diff);
    }
    return total;
}

noinline fn zevI32MaskedAbsdiffSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.gt(zero).bitAnd(bv.gt(zero));
        const diff = av.absDiffAs(bv, u32);
        acc = acc.add(mask.select(u32, diff, U.zero()));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] > 0 and b[i] > 0) {
            const diff = @as(i64, a[i]) - @as(i64, b[i]);
            total += @intCast(if (diff < 0) -diff else diff);
        }
    }
    return total;
}

fn zevI32ClampScalar(data: []const i32, lo: i32, hi: i32) i64 {
    var total: i64 = 0;
    for (data) |value| {
        total += @min(@max(value, lo), hi);
    }
    return total;
}

inline fn zevI32ClampVectorSum(comptime V: type, data: []const i32, lo: i32, hi: i32) i64 {
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const max_abs: usize = @intCast(@max(@abs(lo), @abs(hi)));
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(i32) / @max(@as(usize, 1), max_abs),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

fn zevI32ClampNative(data: []const i32, lo: i32, hi: i32) i64 {
    return zevI32ClampVectorSum(zev.Native(i32), data, lo, hi);
}

fn zevI32ClampWide(data: []const i32, lo: i32, hi: i32) i64 {
    return zevI32ClampVectorSum(zev.Fixed(i32, 1024), data, lo, hi);
}

noinline fn zevI32MaskedClampSum(data: []const i32, lo: i32, hi: i32) i64 {
    const V = zev.Fixed(i32, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const max_abs: usize = @intCast(@max(@abs(lo), @abs(hi)));
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(i32) / @max(@as(usize, 1), max_abs),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

fn zevI32ClampAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(I32ClampFn) {
    const Registry = zev.DispatchRegistry(I32ClampFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevI32ClampScalar },
            .native = .{ .name = "native", .function = zevI32ClampNative },
            .wide = .{ .name = "wide", .function = zevI32ClampWide },
        },
        .features = features,
    };
}

noinline fn zevI32AbsSum(data: []const i32) i64 {
    const V = zev.Fixed(i32, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).abs());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        total += if (data[i] < 0) -@as(i64, data[i]) else @as(i64, data[i]);
    }
    return total;
}

noinline fn zevI32MaskedAbsSum(data: []const i32) i64 {
    const V = zev.Fixed(i32, 1024);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.abs(), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += -@as(i64, data[i]);
    }
    return total;
}

noinline fn zevI32FilterSum(data: []const i32, threshold: i32) i64 {
    const V = zev.Fixed(i32, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

noinline fn zevI32ReverseChecksum(data: []const i32) i64 {
    const V = zev.Fixed(i32, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).reverse());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(i64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(i64);
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

inline fn zevI32MinmaxVectorSum(comptime V: type, data: []const i32) i64 {
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }

    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(i64, min_value) + @as(i64, max_value);
}

noinline fn zevI32MinmaxSum(data: []const i32) i64 {
    if (data.len == 0) return 0;
    return zevI32MinmaxVectorSum(zev.Fixed(i32, 1024), data);
}

noinline fn zevI32MaskedMinmaxSum(data: []const i32) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i32, 1024);
    const zero = V.zero();
    const min_sentinel = V.splat(std.math.maxInt(i32));
    const max_sentinel = V.splat(std.math.minInt(i32));
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(zero);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(i32)) return 0;
    return @as(i64, min_value) + @as(i64, max_value);
}

inline fn zevI32CountEq(data: []const i32, value: i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const value_v = V.splat(value);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        total += V.load(data[i..]).eq(value_v).count() + V.load(data[i + V.lane_count ..]).eq(value_v).count();
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        total += V.load(data[i..]).eq(value_v).count();
    }
    while (i < data.len) : (i += 1) {
        total += @intFromBool(data[i] == value);
    }
    return total;
}

inline fn zevI32CountNe(data: []const i32, value: i32) u64 {
    return @as(u64, @intCast(data.len)) - zevI32CountEq(data, value);
}

inline fn countI32Predicate(data: []const i32, threshold: i32, comptime op: enum { lt, gt, le, ge }) u64 {
    const V = zev.Fixed(i32, 1536);
    const threshold_v = V.splat(threshold);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const a = V.load(data[i..]);
        const b = V.load(data[i + V.lane_count ..]);
        total += switch (op) {
            .lt => a.lt(threshold_v).count() + b.lt(threshold_v).count(),
            .gt => a.gt(threshold_v).count() + b.gt(threshold_v).count(),
            .le => a.le(threshold_v).count() + b.le(threshold_v).count(),
            .ge => a.ge(threshold_v).count() + b.ge(threshold_v).count(),
        };
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        total += switch (op) {
            .lt => v.lt(threshold_v).count(),
            .gt => v.gt(threshold_v).count(),
            .le => v.le(threshold_v).count(),
            .ge => v.ge(threshold_v).count(),
        };
    }
    while (i < data.len) : (i += 1) {
        total += switch (op) {
            .lt => @intFromBool(data[i] < threshold),
            .gt => @intFromBool(data[i] > threshold),
            .le => @intFromBool(data[i] <= threshold),
            .ge => @intFromBool(data[i] >= threshold),
        };
    }
    return total;
}

inline fn zevI32CountLt(data: []const i32, threshold: i32) u64 {
    return countI32Predicate(data, threshold, .lt);
}

inline fn zevI32CountGt(data: []const i32, threshold: i32) u64 {
    return countI32Predicate(data, threshold, .gt);
}

inline fn zevI32CountLe(data: []const i32, threshold: i32) u64 {
    return countI32Predicate(data, threshold, .le);
}

inline fn zevI32CountGe(data: []const i32, threshold: i32) u64 {
    return countI32Predicate(data, threshold, .ge);
}

inline fn zevI32CountRange(data: []const i32, lo: i32, hi: i32) u64 {
    if (lo == 0 and hi == 1) return zevI32CountEq(data, 0);
    return zev.Fixed(i32, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevI32CountClosedRange(data: []const i32, lo: i32, hi: i32) u64 {
    if (lo == 0 and hi == 0) return zevI32CountEq(data, 0);
    return zev.Fixed(i32, 1024).countSliceInClosedRange(data, lo, hi);
}

noinline fn zevI64ReverseChecksum(data: []const i64) i64 {
    const V = zev.Fixed(i64, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).reverse());
    }
    total += acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

noinline fn zevI64AbsdiffSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 1024);
    var total: u64 = 0;
    var acc = V.zero().bitCast(u64);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        acc = acc.addWrap(V.load(a[i..]).absDiffAs(V.load(b[i..]), u64));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        const diff = a[i] -% b[i];
        total +%= if (diff < 0) @as(u64, @intCast(0 -% diff)) else @as(u64, @intCast(diff));
    }
    return total;
}

noinline fn zevI64MaskedAbsdiffSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 1024);
    const U = zev.Fixed(u64, 1024);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = U.zero();
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.gt(zero).bitAnd(bv.gt(zero));
        acc = acc.addWrap(mask.select(u64, av.absDiffAs(bv, u64), U.zero()));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] > 0 and b[i] > 0) {
            const diff = a[i] -% b[i];
            total +%= if (diff < 0) @as(u64, @intCast(0 -% diff)) else @as(u64, @intCast(diff));
        }
    }
    return total;
}

noinline fn zevI64ClampSum(data: []const i64, lo: i64, hi: i64) i64 {
    const V = zev.Fixed(i64, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: i64 = 0;
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
    }
    total += acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevI64MaskedClampSum(data: []const i64, lo: i64, hi: i64) i64 {
    const V = zev.Fixed(i64, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.clamp(lo_v, hi_v), zero));
    }
    total += acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevI64AbsSum(data: []const i64) i64 {
    const V = zev.Fixed(i64, 1024);
    var total: i64 = 0;
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).abs());
    }
    total += acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += if (data[i] < 0) -data[i] else data[i];
    }
    return total;
}

noinline fn zevI64MaskedAbsSum(data: []const i64) i64 {
    const V = zev.Fixed(i64, 1024);
    const zero = V.zero();
    var total: i64 = 0;
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(zero), v.abs(), zero));
    }
    total += acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) total += -data[i];
    }
    return total;
}

noinline fn zevI64FilterSum(data: []const i64, threshold: i64) i64 {
    const V = zev.Fixed(i64, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

noinline fn zevI64MinmaxSum(data: []const i64) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i64, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return min_value + max_value;
}

noinline fn zevI64MaskedMinmaxSum(data: []const i64) i64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(i64, 1024);
    const zero = V.zero();
    const min_sentinel = V.splat(std.math.maxInt(i64));
    const max_sentinel = V.splat(std.math.minInt(i64));
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(zero);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < 0) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(i64)) return 0;
    return min_value + max_value;
}

inline fn zevI64PopcountSum(data: []const i64) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 48 <= data.len) : (i += 48) {
        inline for (0..48) |offset| {
            total += @popCount(@as(u64, @bitCast(data[i + offset])));
        }
    }
    while (i < data.len) : (i += 1) {
        total += @popCount(@as(u64, @bitCast(data[i])));
    }
    return total;
}

inline fn zevI64MaskedPopcountSum(data: []const i64) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 32 <= data.len) : (i += 32) {
        inline for (0..32) |offset| {
            const value = data[i + offset];
            total += @popCount(@as(u64, @bitCast(value)) & (0 -% @as(u64, @intFromBool(value < 0))));
        }
    }
    while (i < data.len) : (i += 1) {
        const value = data[i];
        total += @popCount(@as(u64, @bitCast(value)) & (0 -% @as(u64, @intFromBool(value < 0))));
    }
    return total;
}

inline fn zevI64CountEq(data: []const i64, value: i64) u64 {
    return zev.Fixed(i64, 1024).countSliceEq(data, value);
}

inline fn zevI64CountNe(data: []const i64, value: i64) u64 {
    return zev.Fixed(i64, 1024).countSliceNe(data, value);
}

inline fn zevI64CountLt(data: []const i64, threshold: i64) u64 {
    if (threshold == 0) {
        const V = zev.Fixed(i64, 2048);
        const U = zev.Fixed(u64, 2048);
        const sign_bit_v = U.splat(@as(u64, 1) << 63);
        var total: u64 = 0;
        var i: usize = 0;
        while (i + V.lane_count <= data.len) : (i += V.lane_count) {
            total += V.load(data[i..]).bitCast(u64).ge(sign_bit_v).count();
        }
        while (i < data.len) : (i += 1) {
            total += @intFromBool(data[i] < 0);
        }
        return total;
    }
    return zev.Fixed(i64, 1024).countSliceLt(data, threshold);
}

inline fn zevI64CountGt(data: []const i64, threshold: i64) u64 {
    if (threshold == -1) return zevI64CountGe(data, 0);
    return zev.Fixed(i64, 1024).countSliceGt(data, threshold);
}

inline fn zevI64CountLe(data: []const i64, threshold: i64) u64 {
    if (threshold == -1) return zevI64CountLt(data, 0);
    return zev.Fixed(i64, 1024).countSliceLe(data, threshold);
}

inline fn zevI64CountGe(data: []const i64, threshold: i64) u64 {
    if (threshold == 0) return @as(u64, @intCast(data.len)) - zevI64CountLt(data, 0);
    return zev.Fixed(i64, 1024).countSliceGe(data, threshold);
}

inline fn zevI64CountRange(data: []const i64, lo: i64, hi: i64) u64 {
    if (lo == 0 and hi == 1) return zevI64CountEq(data, 0);
    return zev.Fixed(i64, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevI64CountClosedRange(data: []const i64, lo: i64, hi: i64) u64 {
    if (lo == 0 and hi == 0) return zevI64CountEq(data, 0);
    return zev.Fixed(i64, 1024).countSliceInClosedRange(data, lo, hi);
}

fn addU32VectorToU64(total: *u64, values: anytype) void {
    const lanes = @typeInfo(@TypeOf(values)).vector.len;
    const array: [lanes]u32 = values;
    inline for (array) |value| total.* += value;
}

fn benchmarkI64CountRange(io: std.Io, data: []const i64, lo: i64, hi: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountRange(data, lo, hi);
    const hwy_ref = hwy_i64_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64CountClosedRange(io: std.Io, data: []const i64, lo: i64, hi: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_i64_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn zevU32MinmaxSum(data: []const u32) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u32, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(u64, min_value) + @as(u64, max_value);
}

fn zevU32MinmaxSumSmallFirstVector(data: []const u32) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u32, 1024);
    var i: usize = 0;
    var min_v = V.load(data[i..]);
    var max_v = min_v;
    i += V.lane_count;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(u64, min_value) + @as(u64, max_value);
}

noinline fn zevU32MaskedMinmaxSum(data: []const u32, threshold: u32) u64 {
    if (data.len == 0) return 0;

    const V = zev.Native(u32);
    const threshold_v = V.splat(threshold);
    const min_sentinel = V.splat(std.math.maxInt(u32));
    const max_sentinel = V.zero();
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(threshold_v);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(u32)) return 0;
    return @as(u64, min_value) + @as(u64, max_value);
}

noinline fn zevU32AbsdiffSum(a: []const u32, b: []const u32) u64 {
    const V = zev.Fixed(u32, 1024);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        acc = acc.add(av.max(bv).sub(av.min(bv)));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        total += @max(a[i], b[i]) - @min(a[i], b[i]);
    }
    return total;
}

noinline fn zevU32MaskedAbsdiffSum(a: []const u32, b: []const u32, threshold: u32) u64 {
    const V = zev.Fixed(u32, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @max(@as(usize, 1), @as(usize, threshold - 1)),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mask = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        const diff = av.max(bv).sub(av.min(bv));
        acc = acc.add(V.blend(mask, diff, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += @max(a[i], b[i]) - @min(a[i], b[i]);
    }
    return total;
}

inline fn zevI32PopcountSum(data: []const i32) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    if (data.len < 2048) {
        while (i + 128 <= data.len) : (i += 128) {
            inline for (0..64) |pair_index| {
                const j = i + pair_index * 2;
                const a: u32 = @bitCast(data[j]);
                const b: u32 = @bitCast(data[j + 1]);
                const combined = @as(u64, a) | (@as(u64, b) << 32);
                total += @popCount(combined);
            }
        }
    } else {
        while (i + 96 <= data.len) : (i += 96) {
            inline for (0..48) |pair_index| {
                const j = i + pair_index * 2;
                const a: u32 = @bitCast(data[j]);
                const b: u32 = @bitCast(data[j + 1]);
                const combined = @as(u64, a) | (@as(u64, b) << 32);
                total += @popCount(combined);
            }
        }
    }
    while (i + 1 < data.len) : (i += 2) {
        const a: u32 = @bitCast(data[i]);
        const b: u32 = @bitCast(data[i + 1]);
        const combined = @as(u64, a) | (@as(u64, b) << 32);
        total += @popCount(combined);
    }
    if (i < data.len) {
        total += @popCount(@as(u32, @bitCast(data[i])));
    }
    return total;
}

inline fn negativeI32Bits(value: i32) u32 {
    const bits: u32 = @bitCast(value);
    return bits & (0 -% (bits >> 31));
}

inline fn zevI32MaskedPopcountSum(data: []const i32) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    if (data.len >= 4096) {
        while (i + 64 <= data.len) : (i += 64) {
            inline for (0..32) |pair_index| {
                const j = i + pair_index * 2;
                const a = negativeI32Bits(data[j]);
                const b = negativeI32Bits(data[j + 1]);
                const combined = @as(u64, a) | (@as(u64, b) << 32);
                total += @popCount(combined);
            }
        }
    } else {
        while (i + 24 <= data.len) : (i += 24) {
            inline for (0..12) |pair_index| {
                const j = i + pair_index * 2;
                const a = negativeI32Bits(data[j]);
                const b = negativeI32Bits(data[j + 1]);
                const combined = @as(u64, a) | (@as(u64, b) << 32);
                total += @popCount(combined);
            }
        }
    }
    while (i + 1 < data.len) : (i += 2) {
        const a = negativeI32Bits(data[i]);
        const b = negativeI32Bits(data[i + 1]);
        const combined = @as(u64, a) | (@as(u64, b) << 32);
        total += @popCount(combined);
    }
    if (i < data.len) {
        total += @popCount(negativeI32Bits(data[i]));
    }
    return total;
}

noinline fn zevU32ClampSum(data: []const u32, lo: u32, hi: u32) u64 {
    const V = zev.Fixed(u32, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), std.math.maxInt(u32) / @max(@as(usize, 1), @as(usize, hi)));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevU32MaskedClampSum(data: []const u32, lo: u32, hi: u32, threshold: u32) u64 {
    const V = zev.Fixed(u32, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), std.math.maxInt(u32) / @max(@as(usize, 1), @as(usize, hi)));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v.clamp(lo_v, hi_v), zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total += acc.reduceAddAs(u64);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    total += acc.reduceAddAs(u64);
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

inline fn zevU32CountEq(data: []const u32, value: u32) u64 {
    const V = zev.Fixed(u32, 1024);
    const value_v = V.splat(value);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        total += V.load(data[i..]).eq(value_v).count() + V.load(data[i + V.lane_count ..]).eq(value_v).count();
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        total += V.load(data[i..]).eq(value_v).count();
    }
    while (i < data.len) : (i += 1) {
        total += @intFromBool(data[i] == value);
    }
    return total;
}

inline fn zevU32CountNe(data: []const u32, value: u32) u64 {
    return @as(u64, @intCast(data.len)) - zevU32CountEq(data, value);
}

const U32CountOp = enum { lt, gt, le, ge };

inline fn countU32PredicateFixed(comptime V: type, data: []const u32, threshold: u32, comptime op: U32CountOp) u64 {
    const threshold_v = V.splat(threshold);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        total += switch (op) {
            .lt => v.lt(threshold_v).count(),
            .gt => v.gt(threshold_v).count(),
            .le => v.le(threshold_v).count(),
            .ge => v.ge(threshold_v).count(),
        };
    }
    while (i < data.len) : (i += 1) {
        total += switch (op) {
            .lt => @intFromBool(data[i] < threshold),
            .gt => @intFromBool(data[i] > threshold),
            .le => @intFromBool(data[i] <= threshold),
            .ge => @intFromBool(data[i] >= threshold),
        };
    }
    return total;
}

inline fn countU32Predicate(data: []const u32, threshold: u32, comptime op: U32CountOp) u64 {
    if (data.len < 8192) return countU32PredicateFixed(zev.Fixed(u32, 16384), data, threshold, op);

    const V = zev.Fixed(u32, 1024);
    const threshold_v = V.splat(threshold);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        const a = V.load(data[i..]);
        const b = V.load(data[i + V.lane_count ..]);
        total += switch (op) {
            .lt => a.lt(threshold_v).count() + b.lt(threshold_v).count(),
            .gt => a.gt(threshold_v).count() + b.gt(threshold_v).count(),
            .le => a.le(threshold_v).count() + b.le(threshold_v).count(),
            .ge => a.ge(threshold_v).count() + b.ge(threshold_v).count(),
        };
    }
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        total += switch (op) {
            .lt => v.lt(threshold_v).count(),
            .gt => v.gt(threshold_v).count(),
            .le => v.le(threshold_v).count(),
            .ge => v.ge(threshold_v).count(),
        };
    }
    while (i < data.len) : (i += 1) {
        total += switch (op) {
            .lt => @intFromBool(data[i] < threshold),
            .gt => @intFromBool(data[i] > threshold),
            .le => @intFromBool(data[i] <= threshold),
            .ge => @intFromBool(data[i] >= threshold),
        };
    }
    return total;
}

inline fn zevU32CountLt(data: []const u32, threshold: u32) u64 {
    return countU32Predicate(data, threshold, .lt);
}

inline fn zevU32CountGt(data: []const u32, threshold: u32) u64 {
    return countU32Predicate(data, threshold, .gt);
}

inline fn zevU32CountLe(data: []const u32, threshold: u32) u64 {
    return countU32Predicate(data, threshold, .le);
}

inline fn zevU32CountGe(data: []const u32, threshold: u32) u64 {
    return countU32Predicate(data, threshold, .ge);
}

inline fn zevU32CountRange(data: []const u32, lo: u32, hi: u32) u64 {
    if (lo == 0 and hi == 1) return zevU32CountEq(data, 0);
    return zev.Fixed(u32, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevU32CountClosedRange(data: []const u32, lo: u32, hi: u32) u64 {
    if (lo == 0 and hi == 0) return zevU32CountEq(data, 0);
    return zev.Fixed(u32, 1024).countSliceInClosedRange(data, lo, hi);
}

fn zevU32FilterScalar(data: []const u32, threshold: u32) u64 {
    var total: u64 = 0;
    for (data) |value| {
        if (value < threshold) total += value;
    }
    return total;
}

inline fn zevU32FilterVectorSum(comptime V: type, data: []const u32, threshold: u32) u64 {
    if (threshold == 0) return 0;

    const threshold_v = V.splat(threshold);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, threshold - 1),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.addWrap(V.blend(v.lt(threshold_v), v, V.zero()));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

fn zevU32FilterNative(data: []const u32, threshold: u32) u64 {
    return zevU32FilterVectorSum(zev.Native(u32), data, threshold);
}

fn zevU32FilterWide(data: []const u32, threshold: u32) u64 {
    return zevU32FilterVectorSum(zev.Fixed(u32, 1024), data, threshold);
}

fn zevU32FilterAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(U32FilterFn) {
    const Registry = zev.DispatchRegistry(U32FilterFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevU32FilterScalar },
            .native = .{ .name = "native", .function = zevU32FilterNative },
            .wide = .{ .name = "wide", .function = zevU32FilterWide },
        },
        .features = features,
    };
}

fn zevU32BitmixScalar(a: []const u32, b: []const u32) u64 {
    var total: u64 = 0;
    for (a, b) |av, bv| {
        total += (av ^ bv) & 0x000f_ffff;
    }
    return total;
}

inline fn zevU32BitmixVectorSum(comptime V: type, a: []const u32, b: []const u32) u64 {
    const mask = V.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const mixed = V.load(a[i..]).bitXor(V.load(b[i..])).bitAnd(mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += (a[i] ^ b[i]) & 0x000f_ffff;
    }
    return total;
}

fn zevU32BitmixNative(a: []const u32, b: []const u32) u64 {
    return zevU32BitmixVectorSum(zev.Native(u32), a, b);
}

fn zevU32BitmixWide(a: []const u32, b: []const u32) u64 {
    return zevU32BitmixVectorSum(zev.Fixed(u32, 1024), a, b);
}

noinline fn zevI32BitmixSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const bit_mask = U.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const mixed = V.load(a[i..]).bitXor(V.load(b[i..])).bitCast(u32).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += (@as(u32, @bitCast(a[i])) ^ @as(u32, @bitCast(b[i]))) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevI32ShiftmixSumFixed512(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 512);
    const U = zev.Fixed(u32, 512);
    const bit_mask = U.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u32);
        const bv = V.load(b[i..]).bitCast(u32);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += ((@as(u32, @bitCast(a[i])) << 3) ^ (@as(u32, @bitCast(b[i])) >> 5)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevI32ShiftmixSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const bit_mask = U.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u32);
        const bv = V.load(b[i..]).bitCast(u32);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += ((@as(u32, @bitCast(a[i])) << 3) ^ (@as(u32, @bitCast(b[i])) >> 5)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevI32RotmixSumFixed512(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 512);
    const U = zev.Fixed(u32, 512);
    const bit_mask = U.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u32);
        const bv = V.load(b[i..]).bitCast(u32);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += (std.math.rotl(u32, @as(u32, @bitCast(a[i])), 5) ^ std.math.rotr(u32, @as(u32, @bitCast(b[i])), 7)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevI32RotmixSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const bit_mask = U.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u32);
        const bv = V.load(b[i..]).bitCast(u32);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = U.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += (std.math.rotl(u32, @as(u32, @bitCast(a[i])), 5) ^ std.math.rotr(u32, @as(u32, @bitCast(b[i])), 7)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevI32MaskedBitmixSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const bit_mask = U.splat(0x000f_ffff);
    const one = U.splat(1);
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u32);
        const bv = V.load(b[i..]).bitCast(u32);
        const select_mask = zero_u.subWrap(av.bitAnd(bv).bitShiftRight(31).bitAnd(one));
        const mixed = av.bitXor(bv).bitAnd(bit_mask).bitAnd(select_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += (@as(u32, @bitCast(a[i])) ^ @as(u32, @bitCast(b[i]))) & 0x000f_ffff;
        }
    }
    return total;
}

noinline fn zevI32MaskedBitmixSumFixed512(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 512);
    const U = zev.Fixed(u32, 512);
    const bit_mask = U.splat(0x000f_ffff);
    const one = U.splat(1);
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u32);
        const bv = V.load(b[i..]).bitCast(u32);
        const select_mask = zero_u.subWrap(av.bitAnd(bv).bitShiftRight(31).bitAnd(one));
        const mixed = av.bitXor(bv).bitAnd(bit_mask).bitAnd(select_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += (@as(u32, @bitCast(a[i])) ^ @as(u32, @bitCast(b[i]))) & 0x000f_ffff;
        }
    }
    return total;
}

noinline fn zevI32MaskedRotmixSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const bit_mask = U.splat(0x000f_ffff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const ai = V.load(a[i..]);
        const bi = V.load(b[i..]);
        const selected = ai.lt(zero_i).bitAnd(bi.lt(zero_i));
        const av = ai.bitCast(u32);
        const bv = bi.bitCast(u32);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.addWrap(selected.select(u32, mixed, zero_u));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += (std.math.rotl(u32, @as(u32, @bitCast(a[i])), 5) ^ std.math.rotr(u32, @as(u32, @bitCast(b[i])), 7)) & 0x000f_ffff;
        }
    }
    return total;
}

noinline fn zevI32MaskedShiftmixSum(a: []const i32, b: []const i32) u64 {
    const V = zev.Fixed(i32, 1024);
    const U = zev.Fixed(u32, 1024);
    const bit_mask = U.splat(0x000f_ffff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const ai = V.load(a[i..]);
        const bi = V.load(b[i..]);
        const selected = ai.lt(zero_i).bitAnd(bi.lt(zero_i));
        const av = ai.bitCast(u32);
        const bv = bi.bitCast(u32);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.addWrap(selected.select(u32, mixed, zero_u));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = zero_u;
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total += ((@as(u32, @bitCast(a[i])) << 3) ^ (@as(u32, @bitCast(b[i])) >> 5)) & 0x000f_ffff;
        }
    }
    return total;
}

noinline fn zevU32MaskedBitmixSum(a: []const u32, b: []const u32, threshold: u32) u64 {
    const V = zev.Fixed(u32, 512);
    const bit_mask = V.splat(0x000f_ffff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        const mixed = av.bitXor(bv).bitAnd(bit_mask);
        acc = acc.addWrap(V.blend(selected, mixed, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = zero;
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += (a[i] ^ b[i]) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevU32ShiftmixSum(a: []const u32, b: []const u32) u64 {
    const V = zev.Fixed(u32, 1024);
    const bit_mask = V.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevU32RotmixSum(a: []const u32, b: []const u32) u64 {
    const V = zev.Fixed(u32, 512);
    const bit_mask = V.splat(0x000f_ffff);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        total += (std.math.rotl(u32, a[i], 5) ^ std.math.rotr(u32, b[i], 7)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevU32MaskedRotmixSum(a: []const u32, b: []const u32, threshold: u32) u64 {
    const V = zev.Fixed(u32, 512);
    const bit_mask = V.splat(0x000f_ffff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.addWrap(V.blend(selected, mixed, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += (std.math.rotl(u32, a[i], 5) ^ std.math.rotr(u32, b[i], 7)) & 0x000f_ffff;
    }
    return total;
}

noinline fn zevU32MaskedShiftmixSum(a: []const u32, b: []const u32, threshold: u32) u64 {
    const V = zev.Fixed(u32, 512);
    const bit_mask = V.splat(0x000f_ffff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask);
        acc = acc.addWrap(V.blend(selected, mixed, zero));
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x000f_ffff;
    }
    return total;
}

fn zevU32BitmixAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(U32BitmixFn) {
    const Registry = zev.DispatchRegistry(U32BitmixFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevU32BitmixScalar },
            .native = .{ .name = "native", .function = zevU32BitmixNative },
            .wide = .{ .name = "wide", .function = zevU32BitmixWide },
        },
        .features = features,
    };
}

fn zevU64BitmixScalar(a: []const u64, b: []const u64) u64 {
    var total: u64 = 0;
    for (a, b) |av, bv| {
        total +%= (av ^ bv) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

inline fn zevU64BitmixVectorSum(comptime V: type, a: []const u64, b: []const u64) u64 {
    const mask = V.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        acc0 = acc0.addWrap(a0.bitXor(b0).bitAnd(mask));
        acc1 = acc1.addWrap(a1.bitXor(b1).bitAnd(mask));
        chunks_since_flush += 2;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const mixed = V.load(a[i..]).bitXor(V.load(b[i..])).bitAnd(mask);
        acc = acc.addWrap(mixed);
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= (a[i] ^ b[i]) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevU64MaskedBitmixSum(a: []const u64, b: []const u64, threshold: u64) u64 {
    const V = zev.Fixed(u64, 512);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        acc0 = acc0.addWrap(V.blend(a0.lt(threshold_v).bitAnd(b0.lt(threshold_v)), a0.bitXor(b0).bitAnd(bit_mask), zero));
        acc1 = acc1.addWrap(V.blend(a1.lt(threshold_v).bitAnd(b1.lt(threshold_v)), a1.bitXor(b1).bitAnd(bit_mask), zero));
        acc2 = acc2.addWrap(V.blend(a2.lt(threshold_v).bitAnd(b2.lt(threshold_v)), a2.bitXor(b2).bitAnd(bit_mask), zero));
        acc3 = acc3.addWrap(V.blend(a3.lt(threshold_v).bitAnd(b3.lt(threshold_v)), a3.bitXor(b3).bitAnd(bit_mask), zero));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            chunks_since_flush = 0;
        }
    }
    total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        total +%= V.blend(selected, av.bitXor(bv).bitAnd(bit_mask), zero).reduceAdd();
    }
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total +%= (a[i] ^ b[i]) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

fn zevU64BitmixNative(a: []const u64, b: []const u64) u64 {
    return zevU64BitmixVectorSum(zev.Native(u64), a, b);
}

fn zevU64BitmixWide(a: []const u64, b: []const u64) u64 {
    return zevU64BitmixVectorSum(zev.Fixed(u64, 1024), a, b);
}

noinline fn zevU64ShiftmixSum(a: []const u64, b: []const u64) u64 {
    const V = zev.Native(u64);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        acc0 = acc0.addWrap(a0.bitShiftLeft(3).bitXor(b0.bitShiftRight(5)).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitShiftLeft(3).bitXor(b1.bitShiftRight(5)).bitAnd(bit_mask));
        acc2 = acc2.addWrap(a2.bitShiftLeft(3).bitXor(b2.bitShiftRight(5)).bitAnd(bit_mask));
        acc3 = acc3.addWrap(a3.bitShiftLeft(3).bitXor(b3.bitShiftRight(5)).bitAnd(bit_mask));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        acc = acc.addWrap(av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= ((a[i] << 3) ^ (b[i] >> 5)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevU64ShiftmixSumNative8(a: []const u64, b: []const u64) u64 {
    const V = zev.Native(u64);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var acc4 = V.zero();
    var acc5 = V.zero();
    var acc6 = V.zero();
    var acc7 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 8 * V.lane_count <= a.len) : (i += 8 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        const a4 = V.load(a[i + 4 * V.lane_count ..]);
        const b4 = V.load(b[i + 4 * V.lane_count ..]);
        const a5 = V.load(a[i + 5 * V.lane_count ..]);
        const b5 = V.load(b[i + 5 * V.lane_count ..]);
        const a6 = V.load(a[i + 6 * V.lane_count ..]);
        const b6 = V.load(b[i + 6 * V.lane_count ..]);
        const a7 = V.load(a[i + 7 * V.lane_count ..]);
        const b7 = V.load(b[i + 7 * V.lane_count ..]);
        acc0 = acc0.addWrap(a0.bitShiftLeft(3).bitXor(b0.bitShiftRight(5)).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitShiftLeft(3).bitXor(b1.bitShiftRight(5)).bitAnd(bit_mask));
        acc2 = acc2.addWrap(a2.bitShiftLeft(3).bitXor(b2.bitShiftRight(5)).bitAnd(bit_mask));
        acc3 = acc3.addWrap(a3.bitShiftLeft(3).bitXor(b3.bitShiftRight(5)).bitAnd(bit_mask));
        acc4 = acc4.addWrap(a4.bitShiftLeft(3).bitXor(b4.bitShiftRight(5)).bitAnd(bit_mask));
        acc5 = acc5.addWrap(a5.bitShiftLeft(3).bitXor(b5.bitShiftRight(5)).bitAnd(bit_mask));
        acc6 = acc6.addWrap(a6.bitShiftLeft(3).bitXor(b6.bitShiftRight(5)).bitAnd(bit_mask));
        acc7 = acc7.addWrap(a7.bitShiftLeft(3).bitXor(b7.bitShiftRight(5)).bitAnd(bit_mask));
        chunks_since_flush += 8;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).addWrap(acc4).addWrap(acc5).addWrap(acc6).addWrap(acc7).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            acc4 = V.zero();
            acc5 = V.zero();
            acc6 = V.zero();
            acc7 = V.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).addWrap(acc4).addWrap(acc5).addWrap(acc6).addWrap(acc7);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        acc = acc.addWrap(av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= ((a[i] << 3) ^ (b[i] >> 5)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevU64RotmixSum(a: []const u64, b: []const u64) u64 {
    const V = zev.Native(u64);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        acc0 = acc0.addWrap(a0.bitRotateLeft(5).bitXor(b0.bitRotateRight(7)).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitRotateLeft(5).bitXor(b1.bitRotateRight(7)).bitAnd(bit_mask));
        acc2 = acc2.addWrap(a2.bitRotateLeft(5).bitXor(b2.bitRotateRight(7)).bitAnd(bit_mask));
        acc3 = acc3.addWrap(a3.bitRotateLeft(5).bitXor(b3.bitRotateRight(7)).bitAnd(bit_mask));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        acc = acc.addWrap(av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= (std.math.rotl(u64, a[i], 5) ^ std.math.rotr(u64, b[i], 7)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevU64MaskedShiftmixSum(a: []const u64, b: []const u64, threshold: u64) u64 {
    const V = zev.Fixed(u64, 512);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        acc0 = acc0.addWrap(V.blend(a0.lt(threshold_v).bitAnd(b0.lt(threshold_v)), a0.bitShiftLeft(3).bitXor(b0.bitShiftRight(5)).bitAnd(bit_mask), zero));
        acc1 = acc1.addWrap(V.blend(a1.lt(threshold_v).bitAnd(b1.lt(threshold_v)), a1.bitShiftLeft(3).bitXor(b1.bitShiftRight(5)).bitAnd(bit_mask), zero));
        acc2 = acc2.addWrap(V.blend(a2.lt(threshold_v).bitAnd(b2.lt(threshold_v)), a2.bitShiftLeft(3).bitXor(b2.bitShiftRight(5)).bitAnd(bit_mask), zero));
        acc3 = acc3.addWrap(V.blend(a3.lt(threshold_v).bitAnd(b3.lt(threshold_v)), a3.bitShiftLeft(3).bitXor(b3.bitShiftRight(5)).bitAnd(bit_mask), zero));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            chunks_since_flush = 0;
        }
    }
    total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        total +%= V.blend(selected, av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask), zero).reduceAdd();
    }
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total +%= ((a[i] << 3) ^ (b[i] >> 5)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevU64MaskedRotmixSum(a: []const u64, b: []const u64, threshold: u64) u64 {
    const V = zev.Fixed(u64, 512);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        acc0 = acc0.addWrap(V.blend(a0.lt(threshold_v).bitAnd(b0.lt(threshold_v)), a0.bitRotateLeft(5).bitXor(b0.bitRotateRight(7)).bitAnd(bit_mask), zero));
        acc1 = acc1.addWrap(V.blend(a1.lt(threshold_v).bitAnd(b1.lt(threshold_v)), a1.bitRotateLeft(5).bitXor(b1.bitRotateRight(7)).bitAnd(bit_mask), zero));
        acc2 = acc2.addWrap(V.blend(a2.lt(threshold_v).bitAnd(b2.lt(threshold_v)), a2.bitRotateLeft(5).bitXor(b2.bitRotateRight(7)).bitAnd(bit_mask), zero));
        acc3 = acc3.addWrap(V.blend(a3.lt(threshold_v).bitAnd(b3.lt(threshold_v)), a3.bitRotateLeft(5).bitXor(b3.bitRotateRight(7)).bitAnd(bit_mask), zero));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            chunks_since_flush = 0;
        }
    }
    total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(threshold_v).bitAnd(bv.lt(threshold_v));
        total +%= V.blend(selected, av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask), zero).reduceAdd();
    }
    while (i < a.len) : (i += 1) {
        if (a[i] < threshold and b[i] < threshold) total +%= (std.math.rotl(u64, a[i], 5) ^ std.math.rotr(u64, b[i], 7)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevU64MaskedRotmixSumSignMask(a: []const u64, b: []const u64) u64 {
    const V = zev.Fixed(u64, 1024);
    const bit_mask = V.splat(0x0000_ffff_ffff_ffff);
    const zero = V.zero();
    const one = V.splat(1);
    var total: u64 = 0;
    var acc0 = V.zero();
    var acc1 = V.zero();
    var acc2 = V.zero();
    var acc3 = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        const selected0 = zero.subWrap(a0.bitOr(b0).bitShiftRight(63).bitXor(one));
        const selected1 = zero.subWrap(a1.bitOr(b1).bitShiftRight(63).bitXor(one));
        const selected2 = zero.subWrap(a2.bitOr(b2).bitShiftRight(63).bitXor(one));
        const selected3 = zero.subWrap(a3.bitOr(b3).bitShiftRight(63).bitXor(one));
        acc0 = acc0.addWrap(a0.bitRotateLeft(5).bitXor(b0.bitRotateRight(7)).bitAnd(bit_mask).bitAnd(selected0));
        acc1 = acc1.addWrap(a1.bitRotateLeft(5).bitXor(b1.bitRotateRight(7)).bitAnd(bit_mask).bitAnd(selected1));
        acc2 = acc2.addWrap(a2.bitRotateLeft(5).bitXor(b2.bitRotateRight(7)).bitAnd(bit_mask).bitAnd(selected2));
        acc3 = acc3.addWrap(a3.bitRotateLeft(5).bitXor(b3.bitRotateRight(7)).bitAnd(bit_mask).bitAnd(selected3));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = V.zero();
            acc1 = V.zero();
            acc2 = V.zero();
            acc3 = V.zero();
            chunks_since_flush = 0;
        }
    }
    total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = zero.subWrap(av.bitOr(bv).bitShiftRight(63).bitXor(one));
        total +%= av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask).bitAnd(selected).reduceAdd();
    }
    while (i < a.len) : (i += 1) {
        if (a[i] < 0x8000_0000_0000_0000 and b[i] < 0x8000_0000_0000_0000) total +%= (std.math.rotl(u64, a[i], 5) ^ std.math.rotr(u64, b[i], 7)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevI64BitmixSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 512);
    const U = zev.Fixed(u64, 512);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = U.zero();
    var acc1 = U.zero();
    var acc2 = U.zero();
    var acc3 = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        const a2 = V.load(a[i + 2 * V.lane_count ..]);
        const b2 = V.load(b[i + 2 * V.lane_count ..]);
        const a3 = V.load(a[i + 3 * V.lane_count ..]);
        const b3 = V.load(b[i + 3 * V.lane_count ..]);
        acc0 = acc0.addWrap(a0.bitXor(b0).bitCast(u64).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitXor(b1).bitCast(u64).bitAnd(bit_mask));
        acc2 = acc2.addWrap(a2.bitXor(b2).bitCast(u64).bitAnd(bit_mask));
        acc3 = acc3.addWrap(a3.bitXor(b3).bitCast(u64).bitAnd(bit_mask));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = U.zero();
            acc1 = U.zero();
            acc2 = U.zero();
            acc3 = U.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const mixed = V.load(a[i..]).bitXor(V.load(b[i..])).bitCast(u64).bitAnd(bit_mask);
        acc = acc.addWrap(mixed);
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= (@as(u64, @bitCast(a[i])) ^ @as(u64, @bitCast(b[i]))) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevI64ShiftmixSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 1024);
    const U = zev.Fixed(u64, 1024);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = U.zero();
    var acc1 = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]).bitCast(u64);
        const b0 = V.load(b[i..]).bitCast(u64);
        const a1 = V.load(a[i + V.lane_count ..]).bitCast(u64);
        const b1 = V.load(b[i + V.lane_count ..]).bitCast(u64);
        acc0 = acc0.addWrap(a0.bitShiftLeft(3).bitXor(b0.bitShiftRight(5)).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitShiftLeft(3).bitXor(b1.bitShiftRight(5)).bitAnd(bit_mask));
        chunks_since_flush += 2;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).reduceAdd();
            acc0 = U.zero();
            acc1 = U.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u64);
        const bv = V.load(b[i..]).bitCast(u64);
        acc = acc.addWrap(av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= ((@as(u64, @bitCast(a[i])) << 3) ^ (@as(u64, @bitCast(b[i])) >> 5)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevI64RotmixSumFixed512(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 512);
    const U = zev.Fixed(u64, 512);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = U.zero();
    var acc1 = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]).bitCast(u64);
        const b0 = V.load(b[i..]).bitCast(u64);
        const a1 = V.load(a[i + V.lane_count ..]).bitCast(u64);
        const b1 = V.load(b[i + V.lane_count ..]).bitCast(u64);
        acc0 = acc0.addWrap(a0.bitRotateLeft(5).bitXor(b0.bitRotateRight(7)).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitRotateLeft(5).bitXor(b1.bitRotateRight(7)).bitAnd(bit_mask));
        chunks_since_flush += 2;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).reduceAdd();
            acc0 = U.zero();
            acc1 = U.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u64);
        const bv = V.load(b[i..]).bitCast(u64);
        acc = acc.addWrap(av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= (std.math.rotl(u64, @as(u64, @bitCast(a[i])), 5) ^ std.math.rotr(u64, @as(u64, @bitCast(b[i])), 7)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevI64RotmixSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 1024);
    const U = zev.Fixed(u64, 1024);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    var total: u64 = 0;
    var acc0 = U.zero();
    var acc1 = U.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]).bitCast(u64);
        const b0 = V.load(b[i..]).bitCast(u64);
        const a1 = V.load(a[i + V.lane_count ..]).bitCast(u64);
        const b1 = V.load(b[i + V.lane_count ..]).bitCast(u64);
        acc0 = acc0.addWrap(a0.bitRotateLeft(5).bitXor(b0.bitRotateRight(7)).bitAnd(bit_mask));
        acc1 = acc1.addWrap(a1.bitRotateLeft(5).bitXor(b1.bitRotateRight(7)).bitAnd(bit_mask));
        chunks_since_flush += 2;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).reduceAdd();
            acc0 = U.zero();
            acc1 = U.zero();
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u64);
        const bv = V.load(b[i..]).bitCast(u64);
        acc = acc.addWrap(av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        total +%= (std.math.rotl(u64, @as(u64, @bitCast(a[i])), 5) ^ std.math.rotr(u64, @as(u64, @bitCast(b[i])), 7)) & 0x0000_ffff_ffff_ffff;
    }
    return total;
}

noinline fn zevI64MaskedBitmixSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 512);
    const U = zev.Fixed(u64, 512);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc0 = zero_u;
    var acc1 = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= a.len) : (i += 2 * V.lane_count) {
        const a0 = V.load(a[i..]);
        const b0 = V.load(b[i..]);
        const a1 = V.load(a[i + V.lane_count ..]);
        const b1 = V.load(b[i + V.lane_count ..]);
        acc0 = acc0.addWrap(a0.lt(zero_i).bitAnd(b0.lt(zero_i)).select(u64, a0.bitXor(b0).bitCast(u64).bitAnd(bit_mask), zero_u));
        acc1 = acc1.addWrap(a1.lt(zero_i).bitAnd(b1.lt(zero_i)).select(u64, a1.bitXor(b1).bitCast(u64).bitAnd(bit_mask), zero_u));
        chunks_since_flush += 2;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).reduceAdd();
            acc0 = zero_u;
            acc1 = zero_u;
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const selected = av.lt(zero_i).bitAnd(bv.lt(zero_i));
        const mixed = av.bitXor(bv).bitCast(u64).bitAnd(bit_mask);
        acc = acc.addWrap(selected.select(u64, mixed, zero_u));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total +%= (@as(u64, @bitCast(a[i])) ^ @as(u64, @bitCast(b[i]))) & 0x0000_ffff_ffff_ffff;
        }
    }
    return total;
}

noinline fn zevI64MaskedRotmixSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 512);
    const U = zev.Fixed(u64, 512);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    const zero_i = V.zero();
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc0 = zero_u;
    var acc1 = zero_u;
    var acc2 = zero_u;
    var acc3 = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const ai0 = V.load(a[i..]);
        const bi0 = V.load(b[i..]);
        const ai1 = V.load(a[i + V.lane_count ..]);
        const bi1 = V.load(b[i + V.lane_count ..]);
        const ai2 = V.load(a[i + 2 * V.lane_count ..]);
        const bi2 = V.load(b[i + 2 * V.lane_count ..]);
        const ai3 = V.load(a[i + 3 * V.lane_count ..]);
        const bi3 = V.load(b[i + 3 * V.lane_count ..]);
        const a0 = ai0.bitCast(u64);
        const b0 = bi0.bitCast(u64);
        const a1 = ai1.bitCast(u64);
        const b1 = bi1.bitCast(u64);
        const a2 = ai2.bitCast(u64);
        const b2 = bi2.bitCast(u64);
        const a3 = ai3.bitCast(u64);
        const b3 = bi3.bitCast(u64);
        acc0 = acc0.addWrap(ai0.lt(zero_i).bitAnd(bi0.lt(zero_i)).select(u64, a0.bitRotateLeft(5).bitXor(b0.bitRotateRight(7)).bitAnd(bit_mask), zero_u));
        acc1 = acc1.addWrap(ai1.lt(zero_i).bitAnd(bi1.lt(zero_i)).select(u64, a1.bitRotateLeft(5).bitXor(b1.bitRotateRight(7)).bitAnd(bit_mask), zero_u));
        acc2 = acc2.addWrap(ai2.lt(zero_i).bitAnd(bi2.lt(zero_i)).select(u64, a2.bitRotateLeft(5).bitXor(b2.bitRotateRight(7)).bitAnd(bit_mask), zero_u));
        acc3 = acc3.addWrap(ai3.lt(zero_i).bitAnd(bi3.lt(zero_i)).select(u64, a3.bitRotateLeft(5).bitXor(b3.bitRotateRight(7)).bitAnd(bit_mask), zero_u));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = zero_u;
            acc1 = zero_u;
            acc2 = zero_u;
            acc3 = zero_u;
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const ai = V.load(a[i..]);
        const bi = V.load(b[i..]);
        const av = ai.bitCast(u64);
        const bv = bi.bitCast(u64);
        const selected = ai.lt(zero_i).bitAnd(bi.lt(zero_i));
        const mixed = av.bitRotateLeft(5).bitXor(bv.bitRotateRight(7)).bitAnd(bit_mask);
        acc = acc.addWrap(selected.select(u64, mixed, zero_u));
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total +%= (std.math.rotl(u64, @as(u64, @bitCast(a[i])), 5) ^ std.math.rotr(u64, @as(u64, @bitCast(b[i])), 7)) & 0x0000_ffff_ffff_ffff;
        }
    }
    return total;
}

noinline fn zevI64MaskedShiftmixSum(a: []const i64, b: []const i64) u64 {
    const V = zev.Fixed(i64, 512);
    const U = zev.Fixed(u64, 512);
    const bit_mask = U.splat(0x0000_ffff_ffff_ffff);
    const zero_u = U.zero();
    var total: u64 = 0;
    var acc0 = zero_u;
    var acc1 = zero_u;
    var acc2 = zero_u;
    var acc3 = zero_u;
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + 4 * V.lane_count <= a.len) : (i += 4 * V.lane_count) {
        const a0 = V.load(a[i..]).bitCast(u64);
        const b0 = V.load(b[i..]).bitCast(u64);
        const a1 = V.load(a[i + V.lane_count ..]).bitCast(u64);
        const b1 = V.load(b[i + V.lane_count ..]).bitCast(u64);
        const a2 = V.load(a[i + 2 * V.lane_count ..]).bitCast(u64);
        const b2 = V.load(b[i + 2 * V.lane_count ..]).bitCast(u64);
        const a3 = V.load(a[i + 3 * V.lane_count ..]).bitCast(u64);
        const b3 = V.load(b[i + 3 * V.lane_count ..]).bitCast(u64);
        const selected0 = zero_u.subWrap(a0.bitAnd(b0).bitShiftRight(63));
        const selected1 = zero_u.subWrap(a1.bitAnd(b1).bitShiftRight(63));
        const selected2 = zero_u.subWrap(a2.bitAnd(b2).bitShiftRight(63));
        const selected3 = zero_u.subWrap(a3.bitAnd(b3).bitShiftRight(63));
        acc0 = acc0.addWrap(a0.bitShiftLeft(3).bitXor(b0.bitShiftRight(5)).bitAnd(bit_mask).bitAnd(selected0));
        acc1 = acc1.addWrap(a1.bitShiftLeft(3).bitXor(b1.bitShiftRight(5)).bitAnd(bit_mask).bitAnd(selected1));
        acc2 = acc2.addWrap(a2.bitShiftLeft(3).bitXor(b2.bitShiftRight(5)).bitAnd(bit_mask).bitAnd(selected2));
        acc3 = acc3.addWrap(a3.bitShiftLeft(3).bitXor(b3.bitShiftRight(5)).bitAnd(bit_mask).bitAnd(selected3));
        chunks_since_flush += 4;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3).reduceAdd();
            acc0 = zero_u;
            acc1 = zero_u;
            acc2 = zero_u;
            acc3 = zero_u;
            chunks_since_flush = 0;
        }
    }
    var acc = acc0.addWrap(acc1).addWrap(acc2).addWrap(acc3);
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]).bitCast(u64);
        const bv = V.load(b[i..]).bitCast(u64);
        const selected = zero_u.subWrap(av.bitAnd(bv).bitShiftRight(63));
        const mixed = av.bitShiftLeft(3).bitXor(bv.bitShiftRight(5)).bitAnd(bit_mask).bitAnd(selected);
        acc = acc.addWrap(mixed);
    }
    total +%= acc.reduceAdd();
    while (i < a.len) : (i += 1) {
        if (a[i] < 0 and b[i] < 0) {
            total +%= ((@as(u64, @bitCast(a[i])) << 3) ^ (@as(u64, @bitCast(b[i])) >> 5)) & 0x0000_ffff_ffff_ffff;
        }
    }
    return total;
}

fn zevU64BitmixAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(U64BitmixFn) {
    const Registry = zev.DispatchRegistry(U64BitmixFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevU64BitmixScalar },
            .native = .{ .name = "native", .function = zevU64BitmixNative },
            .wide = .{ .name = "fixed1024", .function = zevU64BitmixWide },
        },
        .features = features,
    };
}

inline fn zevU32PopcountSum(data: []const u32) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    if (data.len < 8192) {
        while (i + 128 <= data.len) : (i += 128) {
            inline for (0..64) |pair_index| {
                const j = i + pair_index * 2;
                const combined = @as(u64, data[j]) | (@as(u64, data[j + 1]) << 32);
                total += @popCount(combined);
            }
        }
    }
    while (i + 64 <= data.len) : (i += 64) {
        inline for (0..32) |pair_index| {
            const j = i + pair_index * 2;
            const combined = @as(u64, data[j]) | (@as(u64, data[j + 1]) << 32);
            total += @popCount(combined);
        }
    }
    while (i + 1 < data.len) : (i += 2) {
        const combined = @as(u64, data[i]) | (@as(u64, data[i + 1]) << 32);
        total += @popCount(combined);
    }
    if (i < data.len) {
        total += @popCount(data[i]);
    }
    return total;
}

inline fn zevU64CountEq(data: []const u64, value: u64) u64 {
    return @as(u64, @intCast(data.len)) - zevU64CountNe(data, value);
}

inline fn zevU64CountNe(data: []const u64, value: u64) u64 {
    const V = zev.Fixed(u64, 1024);
    const value_v = V.splat(value);
    const one = V.splat(1);
    const zero = V.zero();
    var acc0 = zero;
    var acc1 = zero;
    var i: usize = 0;
    while (i + 2 * V.lane_count <= data.len) : (i += 2 * V.lane_count) {
        acc0 = acc0.add(V.load(data[i..]).ne(value_v).select(u64, one, zero));
        acc1 = acc1.add(V.load(data[i + V.lane_count ..]).ne(value_v).select(u64, one, zero));
    }
    var acc = acc0.add(acc1);
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).ne(value_v).select(u64, one, zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total += @intFromBool(data[i] != value);
    }
    return total;
}

inline fn zevU64CountLt(data: []const u64, threshold: u64) u64 {
    if (threshold == 1) return zevU64CountEq(data, 0);
    return zev.Fixed(u64, 1024).countSliceLt(data, threshold);
}

inline fn zevU64CountGt(data: []const u64, threshold: u64) u64 {
    if (threshold == 0) return zevU64CountNe(data, 0);
    return zev.Fixed(u64, 1024).countSliceGt(data, threshold);
}

inline fn zevU64CountLe(data: []const u64, threshold: u64) u64 {
    if (threshold == 0) return zevU64CountEq(data, 0);
    return zev.Fixed(u64, 1024).countSliceLe(data, threshold);
}

inline fn zevU64CountGe(data: []const u64, threshold: u64) u64 {
    if (threshold == 1) return zevU64CountNe(data, 0);
    return zev.Fixed(u64, 1024).countSliceGe(data, threshold);
}

inline fn zevU64CountRange(data: []const u64, lo: u64, hi: u64) u64 {
    if (lo == 0 and hi == 1) return zevU64CountEq(data, 0);
    return zev.Fixed(u64, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevU64CountClosedRange(data: []const u64, lo: u64, hi: u64) u64 {
    if (lo == 0 and hi == 0) return zevU64CountEq(data, 0);
    return zev.Fixed(u64, 1024).countSliceInClosedRange(data, lo, hi);
}

inline fn zevU64PopcountSum(data: []const u64) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 48 <= data.len) : (i += 48) {
        inline for (0..48) |offset| {
            total += @popCount(data[i + offset]);
        }
    }
    while (i < data.len) : (i += 1) {
        total += @popCount(data[i]);
    }
    return total;
}
inline fn zevU64MaskedPopcountSum(data: []const u64, threshold: u64) u64 {
    var total: u64 = 0;
    var i: usize = 0;
    while (i + 32 <= data.len) : (i += 32) {
        inline for (0..32) |offset| {
            const value = data[i + offset];
            total += @popCount(value & (0 -% @as(u64, @intFromBool(value < threshold))));
        }
    }
    while (i < data.len) : (i += 1) {
        const value = data[i];
        total += @popCount(value & (0 -% @as(u64, @intFromBool(value < threshold))));
    }
    return total;
}

fn zevU64MinmaxSum(data: []const u64) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u64, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return min_value +% max_value;
}

noinline fn zevU64MaskedMinmaxSum(data: []const u64, threshold: u64) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u64, 1024);
    const threshold_v = V.splat(threshold);
    const min_sentinel = V.splat(std.math.maxInt(u64));
    const max_sentinel = V.zero();
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(threshold_v);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(u64)) return 0;
    return min_value +% max_value;
}

noinline fn zevU64ClampSum(data: []const u64, lo: u64, hi: u64) u64 {
    const V = zev.Fixed(u64, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.add(V.load(data[i..]).clamp(lo_v, hi_v));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total +%= @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevU64MaskedClampSum(data: []const u64, lo: u64, hi: u64, threshold: u64) u64 {
    const V = zev.Fixed(u64, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.add(V.blend(v.lt(threshold_v), v.clamp(lo_v, hi_v), zero));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total +%= @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevU64FilterSum(data: []const u64, threshold: u64) u64 {
    const V = zev.Fixed(u64, 1024);
    const threshold_v = V.splat(threshold);
    var acc = V.zero();
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        acc = acc.addWrap(V.blend(v.lt(threshold_v), v, V.zero()));
    }
    var total = acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total +%= data[i];
    }
    return total;
}

noinline fn zevU8FilterSum(data: []const u8, threshold: u8) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(u8, 1024);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        total += V.blend(v.lt(threshold_v), v, zero).reduceAddAs(u64);
    }
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += data[i];
    }
    return total;
}

noinline fn zevU8ClampSum(data: []const u8, lo: u8, hi: u8) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(u8, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        total += V.load(data[i..]).clamp(lo_v, hi_v).reduceAddAs(u64);
    }
    while (i < data.len) : (i += 1) {
        total += @min(@max(data[i], lo), hi);
    }
    return total;
}

noinline fn zevU8MaskedClampSum(data: []const u8, lo: u8, hi: u8, threshold: u8) u64 {
    @setEvalBranchQuota(4096);
    const V = zev.Fixed(u8, 1024);
    const lo_v = V.splat(lo);
    const hi_v = V.splat(hi);
    const threshold_v = V.splat(threshold);
    const zero = V.zero();
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        total += V.blend(v.lt(threshold_v), v.clamp(lo_v, hi_v), zero).reduceAddAs(u64);
    }
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) total += @min(@max(data[i], lo), hi);
    }
    return total;
}

inline fn zevU8CountLt(data: []const u8, threshold: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceLt(data, threshold);
}

inline fn zevU8CountEq(data: []const u8, value: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceEq(data, value);
}

inline fn zevU8CountNe(data: []const u8, value: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceNe(data, value);
}

inline fn zevU8CountGt(data: []const u8, threshold: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceGt(data, threshold);
}

inline fn zevU8CountLe(data: []const u8, threshold: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceLe(data, threshold);
}

inline fn zevU8CountGe(data: []const u8, threshold: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceGe(data, threshold);
}

inline fn zevU8CountRange(data: []const u8, lo: u8, hi: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceInRange(data, lo, hi);
}

inline fn zevU8CountClosedRange(data: []const u8, lo: u8, hi: u8) u64 {
    return zev.Fixed(u8, 1024).countSliceInClosedRange(data, lo, hi);
}

noinline fn zevU8ReverseChecksum(data: []const u8) u64 {
    const V = zev.Native(u8);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        total += V.load(data[i..]).reverse().reduceAdd();
    }
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

inline fn zevU32ReverseChecksum(data: []const u32) u64 {
    const V = zev.Fixed(u32, 1024);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks = @max(@as(usize, 1), @min(
        @as(usize, 4096),
        std.math.maxInt(u32) / @as(usize, 0x000f_ffff),
    ));
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.addWrap(V.load(data[i..]).reverse());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            addU32VectorToU64(&total, acc.raw);
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    addU32VectorToU64(&total, acc.raw);
    while (i < data.len) : (i += 1) {
        total += data[i];
    }
    return total;
}

inline fn zevU64ReverseChecksum(data: []const u64) u64 {
    const V = zev.Fixed(u64, 1024);
    var total: u64 = 0;
    var acc = V.zero();
    var chunks_since_flush: usize = 0;
    const flush_chunks: usize = 4096;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        acc = acc.addWrap(V.load(data[i..]).reverse());
        chunks_since_flush += 1;
        if (chunks_since_flush == flush_chunks) {
            total +%= acc.reduceAdd();
            acc = V.zero();
            chunks_since_flush = 0;
        }
    }
    total +%= acc.reduceAdd();
    while (i < data.len) : (i += 1) {
        total +%= data[i];
    }
    return total;
}

fn zevU32GatherStrideScalar(data: []const u32, rows: usize, stride: usize) u64 {
    var total: u64 = 0;
    for (0..rows) |r| {
        total += data[r * stride];
    }
    return total;
}

fn zevU32GatherStrideUnrolled8(data: []const u32, rows: usize, stride: usize) u64 {
    var total: u64 = 0;
    var r: usize = 0;
    while (r + 8 <= rows) : (r += 8) {
        inline for (0..8) |offset| {
            total += data[(r + offset) * stride];
        }
    }
    while (r < rows) : (r += 1) {
        total += data[r * stride];
    }
    return total;
}

fn zevU32GatherStride16Unrolled8(data: []const u32, rows: usize, stride: usize) u64 {
    if (stride != 16) return zevU32GatherStrideUnrolled8(data, rows, stride);

    var acc0: u64 = 0;
    var acc1: u64 = 0;
    var acc2: u64 = 0;
    var acc3: u64 = 0;
    var acc4: u64 = 0;
    var acc5: u64 = 0;
    var acc6: u64 = 0;
    var acc7: u64 = 0;
    var r: usize = 0;
    var index: usize = 0;
    while (r + 8 <= rows) : (r += 8) {
        acc0 += data[index];
        acc1 += data[index + 16];
        acc2 += data[index + 32];
        acc3 += data[index + 48];
        acc4 += data[index + 64];
        acc5 += data[index + 80];
        acc6 += data[index + 96];
        acc7 += data[index + 112];
        index += 128;
    }
    var total = acc0 + acc1 + acc2 + acc3 + acc4 + acc5 + acc6 + acc7;
    while (r < rows) : (r += 1) {
        total += data[index];
        index += 16;
    }
    return total;
}

inline fn zevU32GatherStrideVector(comptime V: type, data: []const u32, rows: usize, stride: usize) u64 {
    var indexes: [V.lane_count]usize = undefined;
    inline for (0..V.lane_count) |i| indexes[i] = i * stride;
    const index_v: V.IndexVector = indexes;

    var total: u64 = 0;
    var r: usize = 0;
    while (r + V.lane_count <= rows) : (r += V.lane_count) {
        total += V.gather(data[r * stride ..], index_v).reduceAdd();
    }
    while (r < rows) : (r += 1) {
        total += data[r * stride];
    }
    return total;
}

fn zevU32GatherStrideNative(data: []const u32, rows: usize, stride: usize) u64 {
    return zevU32GatherStrideVector(zev.Native(u32), data, rows, stride);
}

fn zevU32GatherStrideAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(U32GatherStrideFn) {
    const Registry = zev.DispatchRegistry(U32GatherStrideFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevU32GatherStrideScalar },
            .native = .{ .name = "native-gather", .function = zevU32GatherStrideNative },
            .wide = .{ .name = "stride16-unroll8", .function = zevU32GatherStride16Unrolled8 },
        },
        .features = features,
    };
}

fn zevU64GatherStride16Unrolled8(data: []const u64, rows: usize, stride: usize) u64 {
    if (stride != 16) {
        var fallback_total: u64 = 0;
        for (0..rows) |r| fallback_total +%= data[r * stride];
        return fallback_total;
    }

    var acc0: u64 = 0;
    var acc1: u64 = 0;
    var acc2: u64 = 0;
    var acc3: u64 = 0;
    var acc4: u64 = 0;
    var acc5: u64 = 0;
    var acc6: u64 = 0;
    var acc7: u64 = 0;
    var folded0: u64 = 0;
    var folded1: u64 = 0;
    var chunks_since_fold: usize = 0;
    var r: usize = 0;
    var index: usize = 0;
    while (r + 8 <= rows) : (r += 8) {
        acc0 +%= data[index];
        acc1 +%= data[index + 16];
        acc2 +%= data[index + 32];
        acc3 +%= data[index + 48];
        acc4 +%= data[index + 64];
        acc5 +%= data[index + 80];
        acc6 +%= data[index + 96];
        acc7 +%= data[index + 112];
        index += 128;
        chunks_since_fold += 1;
        if (chunks_since_fold == 8) {
            folded0 +%= acc0 +% acc1 +% acc2 +% acc3;
            folded1 +%= acc4 +% acc5 +% acc6 +% acc7;
            acc0 = 0;
            acc1 = 0;
            acc2 = 0;
            acc3 = 0;
            acc4 = 0;
            acc5 = 0;
            acc6 = 0;
            acc7 = 0;
            chunks_since_fold = 0;
        }
    }
    var total = folded0 +% folded1 +% acc0 +% acc1 +% acc2 +% acc3 +% acc4 +% acc5 +% acc6 +% acc7;
    while (r < rows) : (r += 1) {
        total +%= data[index];
        index += 16;
    }
    return total;
}

fn zevU32ScatterStrideScalar(data: []const u32, out: []u32, rows: usize, stride: usize) void {
    for (0..rows) |r| {
        out[r * stride] = data[r];
    }
}

fn zevU32ScatterStrideUnrolled4(data: []const u32, out: []u32, rows: usize, stride: usize) void {
    var r: usize = 0;
    while (r + 4 <= rows) : (r += 4) {
        inline for (0..4) |offset| {
            out[(r + offset) * stride] = data[r + offset];
        }
    }
    while (r < rows) : (r += 1) {
        out[r * stride] = data[r];
    }
}

fn zevU32ScatterStride16Unrolled4(data: []const u32, out: []u32, rows: usize, stride: usize) void {
    if (stride != 16) return zevU32ScatterStrideUnrolled4(data, out, rows, stride);

    var r: usize = 0;
    var index: usize = 0;
    if (rows >= 1024) {
        while (r + 20 <= rows) : (r += 4) {
            @prefetch(&out[index + 256], .{ .rw = .write, .locality = 3 });
            out[index] = data[r];
            out[index + 16] = data[r + 1];
            out[index + 32] = data[r + 2];
            out[index + 48] = data[r + 3];
            index += 64;
        }
    }
    while (r + 4 <= rows) : (r += 4) {
        out[index] = data[r];
        out[index + 16] = data[r + 1];
        out[index + 32] = data[r + 2];
        out[index + 48] = data[r + 3];
        index += 64;
    }
    while (r < rows) : (r += 1) {
        out[index] = data[r];
        index += 16;
    }
}

inline fn zevU32ScatterStrideVector(comptime V: type, data: []const u32, out: []u32, rows: usize, stride: usize) void {
    var indexes: [V.lane_count]usize = undefined;
    inline for (0..V.lane_count) |i| indexes[i] = i * stride;
    const index_v: V.IndexVector = indexes;

    var r: usize = 0;
    while (r + V.lane_count <= rows) : (r += V.lane_count) {
        V.load(data[r..]).scatter(out[r * stride ..], index_v);
    }
    while (r < rows) : (r += 1) {
        out[r * stride] = data[r];
    }
}

fn zevU32ScatterStrideNative(data: []const u32, out: []u32, rows: usize, stride: usize) void {
    return zevU32ScatterStrideVector(zev.Native(u32), data, out, rows, stride);
}

fn zevU32ScatterStrideAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(U32ScatterStrideFn) {
    const Registry = zev.DispatchRegistry(U32ScatterStrideFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevU32ScatterStrideScalar },
            .native = .{ .name = "native-scatter", .function = zevU32ScatterStrideNative },
            .wide = .{ .name = "stride16-unroll4", .function = zevU32ScatterStride16Unrolled4 },
        },
        .features = features,
    };
}

fn zevU64ScatterStride16SizeTuned(data: []const u64, out: []u64, rows: usize, stride: usize) void {
    if (stride != 16) {
        for (0..rows) |r| out[r * stride] = data[r];
        return;
    }

    var r: usize = 0;
    var index: usize = 0;
    if (rows >= 1024) {
        while (r + 26 <= rows) : (r += 10) {
            @prefetch(&out[index + 256], .{ .rw = .write, .locality = 0 });
            out[index] = data[r];
            out[index + 16] = data[r + 1];
            out[index + 32] = data[r + 2];
            out[index + 48] = data[r + 3];
            out[index + 64] = data[r + 4];
            out[index + 80] = data[r + 5];
            out[index + 96] = data[r + 6];
            out[index + 112] = data[r + 7];
            out[index + 128] = data[r + 8];
            out[index + 144] = data[r + 9];
            index += 160;
        }
    } else {
        while (r + 16 <= rows) : (r += 16) {
            out[index] = data[r];
            out[index + 16] = data[r + 1];
            out[index + 32] = data[r + 2];
            out[index + 48] = data[r + 3];
            out[index + 64] = data[r + 4];
            out[index + 80] = data[r + 5];
            out[index + 96] = data[r + 6];
            out[index + 112] = data[r + 7];
            out[index + 128] = data[r + 8];
            out[index + 144] = data[r + 9];
            out[index + 160] = data[r + 10];
            out[index + 176] = data[r + 11];
            out[index + 192] = data[r + 12];
            out[index + 208] = data[r + 13];
            out[index + 224] = data[r + 14];
            out[index + 240] = data[r + 15];
            index += 256;
        }
    }
    while (r < rows) : (r += 1) {
        out[index] = data[r];
        index += 16;
    }
}

fn checksumScatterU32(values: []const u32, rows: usize, stride: usize) u64 {
    var checksum: u64 = 0;
    for (0..rows) |r| checksum += values[r * stride];
    return checksum;
}

fn checksumScatterU64(values: []const u64, rows: usize, stride: usize) u64 {
    var checksum: u64 = 0;
    for (0..rows) |r| checksum +%= values[r * stride];
    return checksum;
}

fn benchmarkU64ScatterStride(io: std.Io, data: []const u64, zev_out: []u64, hwy_out: []u64, rows: usize, stride: usize, iterations: usize, repeats: usize) !BenchmarkResult {
    zevU64ScatterStride16SizeTuned(data, zev_out, rows, stride);
    hwy_u64_scatter_stride_store(data.ptr, hwy_out.ptr, rows, stride);
    const zev_ref = checksumScatterU64(zev_out, rows, stride);
    const hwy_ref = checksumScatterU64(hwy_out, rows, stride);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;
    const work_out = zev_out;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: usize = 0;
    var hwy_acc: usize = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                zevU64ScatterStride16SizeTuned(data, work_out, rows, stride);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                hwy_u64_scatter_stride_store(data.ptr, work_out.ptr, rows, stride);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                hwy_u64_scatter_stride_store(data.ptr, work_out.ptr, rows, stride);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                zevU64ScatterStride16SizeTuned(data, work_out, rows, stride);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    std.mem.doNotOptimizeAway(checksumScatterU64(work_out, rows, stride));
    std.mem.doNotOptimizeAway(checksumScatterU64(hwy_out, rows, stride));
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn checksumU8(values: []const u8) u64 {
    var checksum: u64 = 0;
    for (values) |value| checksum += value;
    return checksum;
}

fn zevU8SataddBlendStoreScalar(a: []const u8, b: []const u8, out: []u8) void {
    for (a, b, out) |av, bv, *dest| {
        const wide: u16 = @as(u16, av) + @as(u16, bv);
        const sum: u8 = if (wide > 255) 255 else @intCast(wide);
        dest.* = if (sum < 128) sum else 17;
    }
}

inline fn zevU8SataddBlendStoreVector(comptime V: type, a: []const u8, b: []const u8, out: []u8) void {
    const cutoff = V.splat(128);
    const fallback = V.splat(17);
    var i: usize = 0;
    while (i + V.lane_count <= a.len) : (i += V.lane_count) {
        const av = V.load(a[i..]);
        const bv = V.load(b[i..]);
        const sum = av.addSat(bv);
        V.blend(sum.lt(cutoff), sum, fallback).store(out[i..]);
    }
    while (i < a.len) : (i += 1) {
        const wide: u16 = @as(u16, a[i]) + @as(u16, b[i]);
        const sum: u8 = if (wide > 255) 255 else @intCast(wide);
        out[i] = if (sum < 128) sum else 17;
    }
}

fn zevU8SataddBlendStoreNative(a: []const u8, b: []const u8, out: []u8) void {
    return zevU8SataddBlendStoreVector(zev.Native(u8), a, b, out);
}

fn zevU8SataddBlendStoreWide(a: []const u8, b: []const u8, out: []u8) void {
    return zevU8SataddBlendStoreVector(zev.Fixed(u8, 1024), a, b, out);
}

fn zevU8SataddBlendStoreLarge(a: []const u8, b: []const u8, out: []u8) void {
    return zevU8SataddBlendStoreVector(zev.Fixed(u8, 2048), a, b, out);
}

fn zevU8SataddBlendStoreAlgorithm(features: zev.DispatchFeatures) zev.DispatchedAlgorithm(U8SataddBlendStoreFn) {
    const Registry = zev.DispatchRegistry(U8SataddBlendStoreFn);
    return .{
        .registry = Registry{
            .scalar = .{ .name = "scalar", .function = zevU8SataddBlendStoreScalar },
            .native = .{ .name = "native", .function = zevU8SataddBlendStoreNative },
            .wide = .{ .name = "wide", .function = zevU8SataddBlendStoreWide },
        },
        .features = features,
    };
}

noinline fn zevU8MinmaxSum(data: []const u8) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u8, 1024);
    var min_v = V.splat(data[0]);
    var max_v = V.splat(data[0]);
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        min_v = min_v.min(v);
        max_v = max_v.max(v);
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        min_value = @min(min_value, data[i]);
        max_value = @max(max_value, data[i]);
    }
    return @as(u64, min_value) + @as(u64, max_value);
}

noinline fn zevU8MaskedMinmaxSum(data: []const u8, threshold: u8) u64 {
    if (data.len == 0) return 0;

    const V = zev.Fixed(u8, 1024);
    const threshold_v = V.splat(threshold);
    const min_sentinel = V.splat(std.math.maxInt(u8));
    const max_sentinel = V.zero();
    var min_v = min_sentinel;
    var max_v = max_sentinel;
    var i: usize = 0;
    while (i + V.lane_count <= data.len) : (i += V.lane_count) {
        const v = V.load(data[i..]);
        const mask = v.lt(threshold_v);
        min_v = min_v.min(V.blend(mask, v, min_sentinel));
        max_v = max_v.max(V.blend(mask, v, max_sentinel));
    }
    var min_value = min_v.reduceMin();
    var max_value = max_v.reduceMax();
    while (i < data.len) : (i += 1) {
        if (data[i] < threshold) {
            min_value = @min(min_value, data[i]);
            max_value = @max(max_value, data[i]);
        }
    }
    if (min_value == std.math.maxInt(u8)) return 0;
    return @as(u64, min_value) + @as(u64, max_value);
}

fn approximatelyEqual(a: f32, b: f32) bool {
    const diff = @abs(a - b);
    const scale = @max(@abs(a), @abs(b));
    return diff <= 0.01 + scale * 0.0002;
}

fn benchmarkF32MulAdd(io: std.Io, a: []const f32, b: []const f32, c: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MuladdSum(a, b, c);
    const hwy_ref = hwy_f32_muladd_sum(a.ptr, b.ptr, c.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MuladdSum(a, b, c);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_muladd_sum(a.ptr, b.ptr, c.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_muladd_sum(a.ptr, b.ptr, c.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MuladdSum(a, b, c);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MulAddStore(io: std.Io, a: []const f32, b: []const f32, c: []const f32, zev_out: []f32, hwy_out: []f32, iterations: usize, repeats: usize) !BenchmarkResult {
    zevF32MuladdStore(a, b, c, zev_out);
    hwy_f32_muladd_store(a.ptr, b.ptr, c.ptr, hwy_out.ptr, a.len);
    const zev_ref = checksumF32(zev_out);
    const hwy_ref = checksumF32(hwy_out);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;
    const work_out = zev_out;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: usize = 0;
    var hwy_acc: usize = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                zevF32MuladdStore(a, b, c, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                hwy_f32_muladd_store(a.ptr, b.ptr, c.ptr, work_out.ptr, a.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                hwy_f32_muladd_store(a.ptr, b.ptr, c.ptr, work_out.ptr, a.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                zevF32MuladdStore(a, b, c, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    std.mem.doNotOptimizeAway(checksumF32(work_out));
    std.mem.doNotOptimizeAway(checksumF32(hwy_out));
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32SqrtStore(io: std.Io, data: []const f32, zev_out: []f32, hwy_out: []f32, iterations: usize, repeats: usize) !BenchmarkResult {
    zevF32SqrtStore(data, zev_out);
    hwy_f32_sqrt_store(data.ptr, hwy_out.ptr, data.len);
    const zev_ref = checksumF32(zev_out);
    const hwy_ref = checksumF32(hwy_out);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;
    const work_out = zev_out;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: usize = 0;
    var hwy_acc: usize = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                zevF32SqrtStore(data, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                hwy_f32_sqrt_store(data.ptr, work_out.ptr, data.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                hwy_f32_sqrt_store(data.ptr, work_out.ptr, data.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                zevF32SqrtStore(data, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    std.mem.doNotOptimizeAway(checksumF32(work_out));
    std.mem.doNotOptimizeAway(checksumF32(hwy_out));
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64SqrtStore(io: std.Io, data: []const f64, zev_out: []f64, hwy_out: []f64, iterations: usize, repeats: usize) !BenchmarkResult {
    zevF64SqrtStore(data, zev_out);
    hwy_f64_sqrt_store(data.ptr, hwy_out.ptr, data.len);
    const zev_ref = checksumF64(zev_out);
    const hwy_ref = checksumF64(hwy_out);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;
    const work_out = zev_out;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: usize = 0;
    var hwy_acc: usize = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                zevF64SqrtStore(data, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                hwy_f64_sqrt_store(data.ptr, work_out.ptr, data.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                hwy_f64_sqrt_store(data.ptr, work_out.ptr, data.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                zevF64SqrtStore(data, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    std.mem.doNotOptimizeAway(checksumF64(work_out));
    std.mem.doNotOptimizeAway(checksumF64(hwy_out));
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32Sum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32Sum(data);
    const hwy_ref = hwy_f32_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32Sum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32Sum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32AffineSum(io: std.Io, data: []const f32, scale: f32, bias: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32AffineSum(data, scale, bias);
    const hwy_ref = hwy_f32_affine_sum(data.ptr, data.len, scale, bias);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32AffineSum(data, scale, bias);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_affine_sum(data.ptr, data.len, scale, bias);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_affine_sum(data.ptr, data.len, scale, bias);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32AffineSum(data, scale, bias);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32PositiveAffineSum(io: std.Io, data: []const f32, scale: f32, bias: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32PositiveAffineSum(data, scale, bias);
    const hwy_ref = hwy_f32_positive_affine_sum(data.ptr, data.len, scale, bias);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveAffineSum(data, scale, bias);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_affine_sum(data.ptr, data.len, scale, bias);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_affine_sum(data.ptr, data.len, scale, bias);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveAffineSum(data, scale, bias);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32NegativeAffineSum(io: std.Io, data: []const f32, scale: f32, bias: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32NegativeAffineSum(data, scale, bias);
    const hwy_ref = hwy_f32_negative_affine_sum(data.ptr, data.len, scale, bias);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeAffineSum(data, scale, bias);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_affine_sum(data.ptr, data.len, scale, bias);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_affine_sum(data.ptr, data.len, scale, bias);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeAffineSum(data, scale, bias);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32AbsSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32AbsSum(data);
    const hwy_ref = hwy_f32_abs_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32AbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32AbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedAbsSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MaskedAbsSum(data);
    const hwy_ref = hwy_f32_masked_abs_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedAbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedAbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32Minmax(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MinmaxSum(data);
    const hwy_ref = hwy_f32_minmax_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MinmaxSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_minmax_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_minmax_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MinmaxSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32ClampSum(io: std.Io, data: []const f32, lo: f32, hi: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32ClampSum(data, lo, hi);
    const hwy_ref = hwy_f32_clamp_sum(data.ptr, data.len, lo, hi);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedClampSum(io: std.Io, data: []const f32, lo: f32, hi: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MaskedClampSum(data, lo, hi);
    const hwy_ref = hwy_f32_masked_clamp_sum(data.ptr, data.len, lo, hi);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32PositiveSum(io: std.Io, data: []const f32, threshold: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32PositiveSum(data, threshold);
    const hwy_ref = hwy_f32_positive_sum(data.ptr, data.len, threshold);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32FilterSum(io: std.Io, data: []const f32, threshold: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32FilterSum(data, threshold);
    const hwy_ref = hwy_f32_filter_sum(data.ptr, data.len, threshold);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32CountEq(io: std.Io, data: []const f32, value: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountEq(data, value);
    const hwy_ref = hwy_f32_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountNe(io: std.Io, data: []const f32, value: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountNe(data, value);
    const hwy_ref = hwy_f32_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountLt(io: std.Io, data: []const f32, threshold: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountLt(data, threshold);
    const hwy_ref = hwy_f32_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountGt(io: std.Io, data: []const f32, threshold: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountGt(data, threshold);
    const hwy_ref = hwy_f32_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountLe(io: std.Io, data: []const f32, threshold: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountLe(data, threshold);
    const hwy_ref = hwy_f32_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountGe(io: std.Io, data: []const f32, threshold: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountGe(data, threshold);
    const hwy_ref = hwy_f32_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountRange(io: std.Io, data: []const f32, lo: f32, hi: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountRange(data, lo, hi);
    const hwy_ref = hwy_f32_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32CountClosedRange(io: std.Io, data: []const f32, lo: f32, hi: f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_f32_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f32_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF32CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF32DotSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32DotSum(a, b);
    const hwy_ref = hwy_f32_dot_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32DotSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_dot_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_dot_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32DotSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedDotSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MaskedDotSum(a, b);
    const hwy_ref = hwy_f32_masked_dot_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedDotSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_dot_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_dot_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedDotSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32SquareSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32SquareSum(data);
    const hwy_ref = hwy_f32_square_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32SquareSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_square_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_square_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32SquareSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32CubeSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CubeSum(data);
    const hwy_ref = hwy_f32_cube_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32CubeSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_cube_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_cube_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32CubeSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32PositiveCubeSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32PositiveCubeSum(data);
    const hwy_ref = hwy_f32_positive_cube_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveCubeSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_cube_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_cube_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveCubeSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32NegativeCubeSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32NegativeCubeSum(data);
    const hwy_ref = hwy_f32_negative_cube_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeCubeSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_cube_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_cube_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeCubeSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32QuarticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32QuarticSum(data);
    const hwy_ref = hwy_f32_quartic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32QuarticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_quartic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_quartic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32QuarticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32PositiveQuarticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32PositiveQuarticSum(data);
    const hwy_ref = hwy_f32_positive_quartic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveQuarticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_quartic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_quartic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveQuarticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32NegativeQuarticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32NegativeQuarticSum(data);
    const hwy_ref = hwy_f32_negative_quartic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeQuarticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_quartic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_quartic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeQuarticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32QuinticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32QuinticSum(data);
    const hwy_ref = hwy_f32_quintic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32QuinticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_quintic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_quintic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32QuinticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32PositiveQuinticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32PositiveQuinticSum(data);
    const hwy_ref = hwy_f32_positive_quintic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveQuinticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_quintic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_positive_quintic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32PositiveQuinticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32SexticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32SexticSum(data);
    const hwy_ref = hwy_f32_sextic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32SexticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_sextic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_sextic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32SexticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32OcticSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32OcticSum(data);
    const hwy_ref = hwy_f32_octic_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32OcticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_octic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_octic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32OcticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedSquareSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MaskedSquareSum(data);
    const hwy_ref = hwy_f32_masked_square_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedSquareSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_square_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_square_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedSquareSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32NegativeSquareSum(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32NegativeSquareSum(data);
    const hwy_ref = hwy_f32_negative_square_sum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeSquareSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_square_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_square_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeSquareSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32SquaredDistanceSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32SquaredDistanceSum(a, b);
    const hwy_ref = hwy_f32_squared_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32SquaredDistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_squared_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_squared_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32SquaredDistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedSquaredDistanceSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MaskedSquaredDistanceSum(a, b);
    const hwy_ref = hwy_f32_masked_squared_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedSquaredDistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_squared_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_squared_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedSquaredDistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32NegativeSquaredDistanceSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32NegativeSquaredDistanceSum(a, b);
    const hwy_ref = hwy_f32_negative_squared_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeSquaredDistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_squared_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_squared_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeSquaredDistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32L1DistanceSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32L1DistanceSum(a, b);
    const hwy_ref = hwy_f32_l1_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32L1DistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_l1_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_l1_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32L1DistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedL1DistanceSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_fn: *const fn ([]const f32, []const f32) f32 = if (a.len >= 8192) zevF32MaskedL1DistanceSumFixed1024 else zevF32MaskedL1DistanceSum;
    const zev_ref = zev_fn(a, b);
    const hwy_ref = hwy_f32_masked_l1_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zev_fn(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_l1_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_l1_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zev_fn(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32NegativeL1DistanceSum(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32NegativeL1DistanceSum(a, b);
    const hwy_ref = hwy_f32_negative_l1_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeL1DistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_l1_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_negative_l1_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32NegativeL1DistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32CosineSimilarity(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32CosineSimilarity(a, b);
    const hwy_ref = hwy_f32_cosine_similarity(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32CosineSimilarity(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_cosine_similarity(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_cosine_similarity(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32CosineSimilarity(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32MaskedCosineSimilarity(io: std.Io, a: []const f32, b: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32MaskedCosineSimilarity(a, b);
    const hwy_ref = hwy_f32_masked_cosine_similarity(a.ptr, b.ptr, a.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedCosineSimilarity(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_cosine_similarity(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_masked_cosine_similarity(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32MaskedCosineSimilarity(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32ComplexMulAbs2(io: std.Io, ar: []const f32, ai: []const f32, br: []const f32, bi: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32ComplexMulAbs2Sum(ar, ai, br, bi);
    const hwy_ref = hwy_f32_complex_mul_abs2_sum(ar.ptr, ai.ptr, br.ptr, bi.ptr, ar.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32ComplexMulAbs2Sum(ar, ai, br, bi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_complex_mul_abs2_sum(ar.ptr, ai.ptr, br.ptr, bi.ptr, ar.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_complex_mul_abs2_sum(ar.ptr, ai.ptr, br.ptr, bi.ptr, ar.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32ComplexMulAbs2Sum(ar, ai, br, bi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF32Reverse(io: std.Io, data: []const f32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF32ReverseChecksum(data);
    const hwy_ref = hwy_f32_reverse_checksum(data.ptr, data.len);
    if (!approximatelyEqual(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f32 = 0;
    var hwy_acc: f32 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f32_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF32ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Reverse(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64ReverseChecksum(data);
    const hwy_ref = hwy_f64_reverse_checksum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64ComplexMulAbs2(io: std.Io, ar: []const f64, ai: []const f64, br: []const f64, bi: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64ComplexMulAbs2Sum(ar, ai, br, bi);
    const hwy_ref = hwy_f64_complex_mul_abs2_sum(ar.ptr, ai.ptr, br.ptr, bi.ptr, ar.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64ComplexMulAbs2Sum(ar, ai, br, bi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_complex_mul_abs2_sum(ar.ptr, ai.ptr, br.ptr, bi.ptr, ar.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_complex_mul_abs2_sum(ar.ptr, ai.ptr, br.ptr, bi.ptr, ar.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64ComplexMulAbs2Sum(ar, ai, br, bi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn approximatelyEqualF64(a: f64, b: f64) bool {
    const diff = @abs(a - b);
    const scale = @max(@abs(a), @abs(b));
    return diff <= 0.00001 + scale * 0.0000002;
}

fn benchmarkF64MulAdd(io: std.Io, a: []const f64, b: []const f64, c: []const f64, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevF64MuladdAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn: F64MuladdFn = if (a.len >= 8192) zevF64MuladdFixed1024 else selected.function;
    const zev_ref = zev_fn(a, b, c);
    const hwy_ref = hwy_f64_muladd_sum(a.ptr, b.ptr, c.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zev_fn(a, b, c);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_muladd_sum(a.ptr, b.ptr, c.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_muladd_sum(a.ptr, b.ptr, c.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zev_fn(a, b, c);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Sum(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64Sum(data);
    const hwy_ref = hwy_f64_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64Sum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64Sum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64AffineSum(io: std.Io, data: []const f64, scale: f64, bias: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64AffineSum(data, scale, bias);
    const hwy_ref = hwy_f64_affine_sum(data.ptr, data.len, scale, bias);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64AffineSum(data, scale, bias);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_affine_sum(data.ptr, data.len, scale, bias);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_affine_sum(data.ptr, data.len, scale, bias);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64AffineSum(data, scale, bias);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveAffineSum(io: std.Io, data: []const f64, scale: f64, bias: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveAffineSum(data, scale, bias);
    const hwy_ref = hwy_f64_positive_affine_sum(data.ptr, data.len, scale, bias);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveAffineSum(data, scale, bias);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_affine_sum(data.ptr, data.len, scale, bias);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_affine_sum(data.ptr, data.len, scale, bias);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveAffineSum(data, scale, bias);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeAffineSum(io: std.Io, data: []const f64, scale: f64, bias: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64NegativeAffineSum(data, scale, bias);
    const hwy_ref = hwy_f64_negative_affine_sum(data.ptr, data.len, scale, bias);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeAffineSum(data, scale, bias);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_affine_sum(data.ptr, data.len, scale, bias);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_affine_sum(data.ptr, data.len, scale, bias);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeAffineSum(data, scale, bias);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Abs(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64AbsSum(data);
    const hwy_ref = hwy_f64_abs_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64AbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64AbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedAbs(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedAbsSum(data);
    const hwy_ref = hwy_f64_masked_abs_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedAbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedAbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Minmax(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MinmaxSum(data);
    const hwy_ref = hwy_f64_minmax_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MinmaxSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_minmax_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_minmax_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MinmaxSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Clamp(io: std.Io, data: []const f64, lo: f64, hi: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64ClampSum(data, lo, hi);
    const hwy_ref = hwy_f64_clamp_sum(data.ptr, data.len, lo, hi);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedClamp(io: std.Io, data: []const f64, lo: f64, hi: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedClampSum(data, lo, hi);
    const hwy_ref = hwy_f64_masked_clamp_sum(data.ptr, data.len, lo, hi);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveSum(io: std.Io, data: []const f64, threshold: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveSum(data, threshold);
    const hwy_ref = hwy_f64_positive_sum(data.ptr, data.len, threshold);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Filter(io: std.Io, data: []const f64, threshold: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64FilterSum(data, threshold);
    const hwy_ref = hwy_f64_filter_sum(data.ptr, data.len, threshold);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64CountNe(io: std.Io, data: []const f64, value: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64CountNe(data, value);
    const hwy_ref = hwy_f64_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF64CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f64_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f64_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF64CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF64CountLt(io: std.Io, data: []const f64, threshold: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64CountLt(data, threshold);
    const hwy_ref = hwy_f64_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF64CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f64_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f64_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF64CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}
fn benchmarkF64CountGe(io: std.Io, data: []const f64, threshold: f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64CountGe(data, threshold);
    const hwy_ref = hwy_f64_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF64CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f64_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_f64_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevF64CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkF64Dot(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64DotSum(a, b);
    const hwy_ref = hwy_f64_dot_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64DotSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_dot_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_dot_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64DotSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedDot(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedDotSum(a, b);
    const hwy_ref = hwy_f64_masked_dot_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedDotSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_dot_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_dot_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedDotSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Square(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64SquareSum(data);
    const hwy_ref = hwy_f64_square_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64SquareSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_square_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_square_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64SquareSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Cube(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64CubeSum(data);
    const hwy_ref = hwy_f64_cube_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64CubeSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_cube_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_cube_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64CubeSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveCube(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveCubeSum(data);
    const hwy_ref = hwy_f64_positive_cube_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveCubeSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_cube_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_cube_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveCubeSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeCube(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64NegativeCubeSum(data);
    const hwy_ref = hwy_f64_negative_cube_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeCubeSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_cube_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_cube_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeCubeSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Quartic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64QuarticSum(data);
    const hwy_ref = hwy_f64_quartic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64QuarticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_quartic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_quartic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64QuarticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveQuartic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveQuarticSum(data);
    const hwy_ref = hwy_f64_positive_quartic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveQuarticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_quartic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_quartic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveQuarticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeQuartic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64NegativeQuarticSum(data);
    const hwy_ref = hwy_f64_negative_quartic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeQuarticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_quartic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_quartic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeQuarticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Quintic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64QuinticSum(data);
    const hwy_ref = hwy_f64_quintic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64QuinticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_quintic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_quintic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64QuinticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveQuintic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveQuinticSum(data);
    const hwy_ref = hwy_f64_positive_quintic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveQuinticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_quintic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_quintic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveQuinticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Sextic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64SexticSum(data);
    const hwy_ref = hwy_f64_sextic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64SexticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_sextic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_sextic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64SexticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveSextic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveSexticSum(data);
    const hwy_ref = hwy_f64_positive_sextic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveSexticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_sextic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_sextic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveSexticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeSextic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64NegativeSexticSum(data);
    const hwy_ref = hwy_f64_negative_sextic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeSexticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_sextic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_sextic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeSexticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64Octic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64OcticSum(data);
    const hwy_ref = hwy_f64_octic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64OcticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_octic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_octic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64OcticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64PositiveOctic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64PositiveOcticSum(data);
    const hwy_ref = hwy_f64_positive_octic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveOcticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_octic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_positive_octic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64PositiveOcticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeOctic(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64NegativeOcticSum(data);
    const hwy_ref = hwy_f64_negative_octic_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeOcticSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_octic_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_octic_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeOcticSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedSquare(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedSquareSum(data);
    const hwy_ref = hwy_f64_masked_square_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedSquareSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_square_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_square_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedSquareSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeSquare(io: std.Io, data: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64NegativeSquareSum(data);
    const hwy_ref = hwy_f64_negative_square_sum(data.ptr, data.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeSquareSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_square_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_square_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64NegativeSquareSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64SquaredDistance(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64SquaredDistanceSum(a, b);
    const hwy_ref = hwy_f64_squared_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64SquaredDistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_squared_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_squared_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64SquaredDistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedSquaredDistance(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedSquaredDistanceSum(a, b);
    const hwy_ref = hwy_f64_masked_squared_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedSquaredDistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_squared_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_squared_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedSquaredDistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64NegativeSquaredDistance(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_medium_same3 = a.len >= 2048 and a.len < 8192;
    const zev_ref = if (use_medium_same3) zevF64NegativeSquaredDistanceSumMediumSame3(a, b) else zevF64NegativeSquaredDistanceSum(a, b);
    const hwy_ref = hwy_f64_negative_squared_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_medium_same3) {
                for (0..iterations) |_| zev_acc += zevF64NegativeSquaredDistanceSumMediumSame3(a, b);
            } else {
                for (0..iterations) |_| zev_acc += zevF64NegativeSquaredDistanceSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_squared_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_negative_squared_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_medium_same3) {
                for (0..iterations) |_| zev_acc += zevF64NegativeSquaredDistanceSumMediumSame3(a, b);
            } else {
                for (0..iterations) |_| zev_acc += zevF64NegativeSquaredDistanceSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64L1Distance(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64L1DistanceSum(a, b);
    const hwy_ref = hwy_f64_l1_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64L1DistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_l1_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_l1_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64L1DistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedL1Distance(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedL1DistanceSum(a, b);
    const hwy_ref = hwy_f64_masked_l1_distance_sum(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedL1DistanceSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_l1_distance_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_l1_distance_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedL1DistanceSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64CosineSimilarity(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64CosineSimilarity(a, b);
    const hwy_ref = hwy_f64_cosine_similarity(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64CosineSimilarity(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_cosine_similarity(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_cosine_similarity(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64CosineSimilarity(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkF64MaskedCosineSimilarity(io: std.Io, a: []const f64, b: []const f64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevF64MaskedCosineSimilarity(a, b);
    const hwy_ref = hwy_f64_masked_cosine_similarity(a.ptr, b.ptr, a.len);
    if (!approximatelyEqualF64(zev_ref, hwy_ref)) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: f64 = 0;
    var hwy_acc: f64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedCosineSimilarity(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_cosine_similarity(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc += hwy_f64_masked_cosine_similarity(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc += zevF64MaskedCosineSimilarity(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = zev_ref,
        .highway_value = hwy_ref,
    };
}

fn benchmarkI8Reverse(io: std.Io, data: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8ReverseChecksum(data);
    const hwy_ref = hwy_i8_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8Minmax(io: std.Io, data: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8MinmaxSum(data);
    const hwy_ref = hwy_i8_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MinmaxSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_minmax_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_minmax_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MinmaxSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8MaskedMinmax(io: std.Io, data: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8MaskedMinmaxSum(data);
    const hwy_ref = hwy_i8_masked_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedMinmaxSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_minmax_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_minmax_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedMinmaxSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8Clamp(io: std.Io, data: []const i8, lo: i8, hi: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8ClampSum(data, lo, hi);
    const hwy_ref = hwy_i8_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8MaskedClamp(io: std.Io, data: []const i8, lo: i8, hi: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8MaskedClampSum(data, lo, hi);
    const hwy_ref = hwy_i8_masked_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8Abs(io: std.Io, data: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8AbsSum(data);
    const hwy_ref = hwy_i8_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8AbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8AbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8MaskedAbs(io: std.Io, data: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8MaskedAbsSum(data);
    const hwy_ref = hwy_i8_masked_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedAbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedAbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8Filter(io: std.Io, data: []const i8, threshold: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8FilterSum(data, threshold);
    const hwy_ref = hwy_i8_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8Absdiff(io: std.Io, a: []const i8, b: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8AbsdiffSum(a, b);
    const hwy_ref = hwy_i8_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8AbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8AbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8MaskedAbsdiff(io: std.Io, a: []const i8, b: []const i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8MaskedAbsdiffSum(a, b);
    const hwy_ref = hwy_i8_masked_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedAbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8MaskedAbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountEq(io: std.Io, data: []const i8, value: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountEq(data, value);
    const hwy_ref = hwy_i8_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountNe(io: std.Io, data: []const i8, value: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountNe(data, value);
    const hwy_ref = hwy_i8_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountLt(io: std.Io, data: []const i8, threshold: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountLt(data, threshold);
    const hwy_ref = hwy_i8_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountGt(io: std.Io, data: []const i8, threshold: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountGt(data, threshold);
    const hwy_ref = hwy_i8_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountLe(io: std.Io, data: []const i8, threshold: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountLe(data, threshold);
    const hwy_ref = hwy_i8_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountGe(io: std.Io, data: []const i8, threshold: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountGe(data, threshold);
    const hwy_ref = hwy_i8_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountRange(io: std.Io, data: []const i8, lo: i8, hi: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountRange(data, lo, hi);
    const hwy_ref = hwy_i8_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI8CountClosedRange(io: std.Io, data: []const i8, lo: i8, hi: i8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI8CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_i8_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i8_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI8CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Absdiff(io: std.Io, a: []const i16, b: []const i16, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevI16AbsdiffAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    const zev_ref = algorithm.call(.{ a, b });
    const hwy_ref = hwy_i16_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedAbsdiff(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedAbsdiffSum(a, b);
    const hwy_ref = hwy_i16_masked_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedAbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedAbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Abs(io: std.Io, data: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16AbsSum(data);
    const hwy_ref = hwy_i16_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16AbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16AbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedAbs(io: std.Io, data: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedAbsSum(data);
    const hwy_ref = hwy_i16_masked_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedAbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedAbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Filter(io: std.Io, data: []const i16, threshold: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16FilterSum(data, threshold);
    const hwy_ref = hwy_i16_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Clamp(io: std.Io, data: []const i16, lo: i16, hi: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16ClampSum(data, lo, hi);
    const hwy_ref = hwy_i16_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedClamp(io: std.Io, data: []const i16, lo: i16, hi: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedClampSum(data, lo, hi);
    const hwy_ref = hwy_i16_masked_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountLt(io: std.Io, data: []const i16, threshold: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountLt(data, threshold);
    const hwy_ref = hwy_i16_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountEq(io: std.Io, data: []const i16, value: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountEq(data, value);
    const hwy_ref = hwy_i16_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}
fn benchmarkI16CountNe(io: std.Io, data: []const i16, value: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountNe(data, value);
    const hwy_ref = hwy_i16_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountGt(io: std.Io, data: []const i16, threshold: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountGt(data, threshold);
    const hwy_ref = hwy_i16_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountLe(io: std.Io, data: []const i16, threshold: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountLe(data, threshold);
    const hwy_ref = hwy_i16_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountGe(io: std.Io, data: []const i16, threshold: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountGe(data, threshold);
    const hwy_ref = hwy_i16_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountRange(io: std.Io, data: []const i16, lo: i16, hi: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountRange(data, lo, hi);
    const hwy_ref = hwy_i16_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16CountClosedRange(io: std.Io, data: []const i16, lo: i16, hi: i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_i16_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Reverse(io: std.Io, data: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16ReverseChecksum(data);
    const hwy_ref = hwy_i16_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Minmax(io: std.Io, data: []i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MinmaxSum(data);
    const hwy_ref = hwy_i16_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;
    var salt: i16 = -64;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevI16MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_i16_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_i16_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevI16MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Popcount(io: std.Io, data: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16PopcountSum(data);
    const hwy_ref = hwy_i16_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16PopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16PopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Bitmix(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16BitmixSum(a, b);
    const hwy_ref = hwy_i16_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16BitmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16BitmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Shiftmix(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16ShiftmixSum(a, b);
    const hwy_ref = hwy_i16_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16ShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16ShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16Rotmix(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16RotmixSum(a, b);
    const hwy_ref = hwy_i16_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16RotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16RotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedBitmix(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedBitmixSum(a, b);
    const hwy_ref = hwy_i16_masked_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedBitmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedBitmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedMinmax(io: std.Io, data: []i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedMinmaxSum(data);
    const hwy_ref = hwy_i16_masked_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;
    var salt: i16 = -64;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevI16MaskedMinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_i16_masked_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_i16_masked_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevI16MaskedMinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedRotmix(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedRotmixSum(a, b);
    const hwy_ref = hwy_i16_masked_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedRotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedRotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI16MaskedShiftmix(io: std.Io, a: []const i16, b: []const i16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI16MaskedShiftmixSum(a, b);
    const hwy_ref = hwy_i16_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i16_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI16MaskedShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Absdiff(io: std.Io, a: []const u16, b: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_large_fixed2048 = a.len >= 8192;
    const zev_ref = if (use_large_fixed2048) zevU16AbsdiffSumLargeFixed2048(a, b) else zevU16AbsdiffSum(a, b);
    const hwy_ref = hwy_u16_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_large_fixed2048) {
                for (0..iterations) |_| zev_acc +%= zevU16AbsdiffSumLargeFixed2048(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevU16AbsdiffSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_large_fixed2048) {
                for (0..iterations) |_| zev_acc +%= zevU16AbsdiffSumLargeFixed2048(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevU16AbsdiffSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16MaskedAbsdiff(io: std.Io, a: []const u16, b: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MaskedAbsdiffSum(a, b);
    const hwy_ref = hwy_u16_masked_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedAbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedAbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Clamp(io: std.Io, data: []const u16, lo: u16, hi: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16ClampSum(data, lo, hi);
    const hwy_ref = hwy_u16_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16MaskedClamp(io: std.Io, data: []const u16, lo: u16, hi: u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MaskedClampSum(data, lo, hi, threshold);
    const hwy_ref = hwy_u16_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedClampSum(data, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedClampSum(data, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Minmax(io: std.Io, data: []u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MinmaxSum(data);
    const hwy_ref = hwy_u16_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;
    var salt: u16 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevU16MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_u16_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_u16_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevU16MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16MaskedMinmax(io: std.Io, data: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MaskedMinmaxSum(data, threshold);
    const hwy_ref = hwy_u16_masked_minmax_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedMinmaxSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_minmax_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_minmax_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedMinmaxSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Bitmix(io: std.Io, a: []const u16, b: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16BitmixSum(a, b);
    const hwy_ref = hwy_u16_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16BitmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16BitmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16MaskedBitmix(io: std.Io, a: []const u16, b: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MaskedBitmixSum(a, b, threshold);
    const hwy_ref = hwy_u16_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedBitmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedBitmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Shiftmix(io: std.Io, a: []const u16, b: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16ShiftmixSum(a, b);
    const hwy_ref = hwy_u16_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16ShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16ShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Rotmix(io: std.Io, a: []const u16, b: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16RotmixSum(a, b);
    const hwy_ref = hwy_u16_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16RotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16RotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16MaskedRotmix(io: std.Io, a: []const u16, b: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MaskedRotmixSum(a, b, threshold);
    const hwy_ref = hwy_u16_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedRotmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedRotmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16MaskedShiftmix(io: std.Io, a: []const u16, b: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16MaskedShiftmixSum(a, b, threshold);
    const hwy_ref = hwy_u16_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedShiftmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16MaskedShiftmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Popcount(io: std.Io, data: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16PopcountSum(data);
    const hwy_ref = hwy_u16_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16PopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16PopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Filter(io: std.Io, data: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16FilterSum(data, threshold);
    const hwy_ref = hwy_u16_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountLt(io: std.Io, data: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountLt(data, threshold);
    const hwy_ref = hwy_u16_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountEq(io: std.Io, data: []const u16, value: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountEq(data, value);
    const hwy_ref = hwy_u16_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}
fn benchmarkU16CountNe(io: std.Io, data: []const u16, value: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountNe(data, value);
    const hwy_ref = hwy_u16_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountGt(io: std.Io, data: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountGt(data, threshold);
    const hwy_ref = hwy_u16_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountLe(io: std.Io, data: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountLe(data, threshold);
    const hwy_ref = hwy_u16_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountGe(io: std.Io, data: []const u16, threshold: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountGe(data, threshold);
    const hwy_ref = hwy_u16_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountRange(io: std.Io, data: []const u16, lo: u16, hi: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountRange(data, lo, hi);
    const hwy_ref = hwy_u16_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16CountClosedRange(io: std.Io, data: []const u16, lo: u16, hi: u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_u16_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU16Reverse(io: std.Io, data: []const u16, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU16ReverseChecksum(data);
    const hwy_ref = hwy_u16_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u16_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU16ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Absdiff(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32AbsdiffSum(a, b);
    const hwy_ref = hwy_i32_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32AbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32AbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedAbsdiff(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedAbsdiffSum(a, b);
    const hwy_ref = hwy_i32_masked_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedAbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedAbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Clamp(io: std.Io, data: []const i32, lo: i32, hi: i32, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevI32ClampAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    const zev_ref = algorithm.call(.{ data, lo, hi });
    const hwy_ref = hwy_i32_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedClamp(io: std.Io, data: []const i32, lo: i32, hi: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedClampSum(data, lo, hi);
    const hwy_ref = hwy_i32_masked_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Abs(io: std.Io, data: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32AbsSum(data);
    const hwy_ref = hwy_i32_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32AbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32AbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedAbs(io: std.Io, data: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedAbsSum(data);
    const hwy_ref = hwy_i32_masked_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedAbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedAbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Filter(io: std.Io, data: []const i32, threshold: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32FilterSum(data, threshold);
    const hwy_ref = hwy_i32_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Reverse(io: std.Io, data: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32ReverseChecksum(data);
    const hwy_ref = hwy_i32_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Minmax(io: std.Io, data: []i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MinmaxSum(data);
    const hwy_ref = hwy_i32_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;
    var salt: i32 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevI32MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_i32_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_i32_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevI32MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountEq(io: std.Io, data: []const i32, value: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountEq(data, value);
    const hwy_ref = hwy_i32_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountLt(io: std.Io, data: []const i32, threshold: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountLt(data, threshold);
    const hwy_ref = hwy_i32_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountGt(io: std.Io, data: []const i32, threshold: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountGt(data, threshold);
    const hwy_ref = hwy_i32_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountLe(io: std.Io, data: []const i32, threshold: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountLe(data, threshold);
    const hwy_ref = hwy_i32_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountGe(io: std.Io, data: []const i32, threshold: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountGe(data, threshold);
    const hwy_ref = hwy_i32_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountRange(io: std.Io, data: []const i32, lo: i32, hi: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountRange(data, lo, hi);
    const hwy_ref = hwy_i32_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountClosedRange(io: std.Io, data: []const i32, lo: i32, hi: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_i32_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Popcount(io: std.Io, data: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32PopcountSum(data);
    const hwy_ref = hwy_i32_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32PopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32PopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedPopcount(io: std.Io, data: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedPopcountSum(data);
    const hwy_ref = hwy_i32_masked_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedPopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedPopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Bitmix(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32BitmixSum(a, b);
    const hwy_ref = hwy_i32_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32BitmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32BitmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Shiftmix(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_fixed512 = a.len < 2048;
    const zev_ref = if (use_fixed512) zevI32ShiftmixSumFixed512(a, b) else zevI32ShiftmixSum(a, b);
    const hwy_ref = hwy_i32_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI32ShiftmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI32ShiftmixSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI32ShiftmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI32ShiftmixSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32Rotmix(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_fixed512 = a.len < 2048;
    const zev_ref = if (use_fixed512) zevI32RotmixSumFixed512(a, b) else zevI32RotmixSum(a, b);
    const hwy_ref = hwy_i32_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI32RotmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI32RotmixSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI32RotmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI32RotmixSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedBitmix(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_fixed512 = a.len < 2048;
    const zev_ref = if (use_fixed512) zevI32MaskedBitmixSumFixed512(a, b) else zevI32MaskedBitmixSum(a, b);
    const hwy_ref = hwy_i32_masked_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI32MaskedBitmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI32MaskedBitmixSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI32MaskedBitmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI32MaskedBitmixSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedRotmix(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedRotmixSum(a, b);
    const hwy_ref = hwy_i32_masked_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedRotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedRotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedShiftmix(io: std.Io, a: []const i32, b: []const i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedShiftmixSum(a, b);
    const hwy_ref = hwy_i32_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32MaskedShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Reverse(io: std.Io, data: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64ReverseChecksum(data);
    const hwy_ref = hwy_i64_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Absdiff(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64AbsdiffSum(a, b);
    const hwy_ref = hwy_i64_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64AbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64AbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedAbsdiff(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedAbsdiffSum(a, b);
    const hwy_ref = hwy_i64_masked_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedAbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedAbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Clamp(io: std.Io, data: []const i64, lo: i64, hi: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64ClampSum(data, lo, hi);
    const hwy_ref = hwy_i64_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedClamp(io: std.Io, data: []const i64, lo: i64, hi: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedClampSum(data, lo, hi);
    const hwy_ref = hwy_i64_masked_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Abs(io: std.Io, data: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64AbsSum(data);
    const hwy_ref = hwy_i64_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64AbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64AbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedAbs(io: std.Io, data: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedAbsSum(data);
    const hwy_ref = hwy_i64_masked_abs_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedAbsSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_abs_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_abs_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedAbsSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Filter(io: std.Io, data: []const i64, threshold: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64FilterSum(data, threshold);
    const hwy_ref = hwy_i64_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32MaskedMinmax(io: std.Io, data: []i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32MaskedMinmaxSum(data);
    const hwy_ref = hwy_i32_masked_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;
    var salt: i32 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevI32MaskedMinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_i32_masked_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_i32_masked_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevI32MaskedMinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedMinmax(io: std.Io, data: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedMinmaxSum(data);
    const hwy_ref = hwy_i64_masked_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedMinmaxSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_minmax_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_minmax_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedMinmaxSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Minmax(io: std.Io, data: []i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MinmaxSum(data);
    const hwy_ref = hwy_i64_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: i64 = 0;
    var hwy_acc: i64 = 0;
    var salt: i64 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevI64MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_i64_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_i64_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevI64MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Popcount(io: std.Io, data: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64PopcountSum(data);
    const hwy_ref = hwy_i64_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64PopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64PopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedPopcount(io: std.Io, data: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedPopcountSum(data);
    const hwy_ref = hwy_i64_masked_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedPopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedPopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Bitmix(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64BitmixSum(a, b);
    const hwy_ref = hwy_i64_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64BitmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64BitmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Shiftmix(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64ShiftmixSum(a, b);
    const hwy_ref = hwy_i64_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64ShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64ShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64Rotmix(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_fixed512 = a.len >= 2048;
    const zev_ref = if (use_fixed512) zevI64RotmixSumFixed512(a, b) else zevI64RotmixSum(a, b);
    const hwy_ref = hwy_i64_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI64RotmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI64RotmixSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_fixed512) {
                for (0..iterations) |_| zev_acc +%= zevI64RotmixSumFixed512(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevI64RotmixSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedBitmix(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedBitmixSum(a, b);
    const hwy_ref = hwy_i64_masked_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedBitmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedBitmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedRotmix(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedRotmixSum(a, b);
    const hwy_ref = hwy_i64_masked_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedRotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedRotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64MaskedShiftmix(io: std.Io, a: []const i64, b: []const i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64MaskedShiftmixSum(a, b);
    const hwy_ref = hwy_i64_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_masked_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64MaskedShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64CountEq(io: std.Io, data: []const i64, value: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountEq(data, value);
    const hwy_ref = hwy_i64_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64CountNe(io: std.Io, data: []const i64, value: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountNe(data, value);
    const hwy_ref = hwy_i64_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64CountLt(io: std.Io, data: []const i64, threshold: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountLt(data, threshold);
    const hwy_ref = hwy_i64_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}
fn benchmarkI64CountGt(io: std.Io, data: []const i64, threshold: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountGt(data, threshold);
    const hwy_ref = hwy_i64_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64CountLe(io: std.Io, data: []const i64, threshold: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountLe(data, threshold);
    const hwy_ref = hwy_i64_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI64CountGe(io: std.Io, data: []const i64, threshold: i64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI64CountGe(data, threshold);
    const hwy_ref = hwy_i64_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i64_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI64CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Absdiff(io: std.Io, a: []const u32, b: []const u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32AbsdiffSum(a, b);
    const hwy_ref = hwy_u32_absdiff_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32AbsdiffSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_absdiff_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_absdiff_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32AbsdiffSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32MaskedAbsdiff(io: std.Io, a: []const u32, b: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32MaskedAbsdiffSum(a, b, threshold);
    const hwy_ref = hwy_u32_masked_absdiff_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedAbsdiffSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_absdiff_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_absdiff_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedAbsdiffSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Minmax(io: std.Io, data: []u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_small_first_vector = data.len < 2048;
    const zev_ref = if (use_small_first_vector) zevU32MinmaxSumSmallFirstVector(data) else zevU32MinmaxSum(data);
    const hwy_ref = hwy_u32_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;
    var salt: u32 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= if (use_small_first_vector) zevU32MinmaxSumSmallFirstVector(data) else zevU32MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_u32_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_u32_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= if (use_small_first_vector) zevU32MinmaxSumSmallFirstVector(data) else zevU32MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32MaskedMinmax(io: std.Io, data: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32MaskedMinmaxSum(data, threshold);
    const hwy_ref = hwy_u32_masked_minmax_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedMinmaxSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_minmax_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_minmax_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedMinmaxSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Clamp(io: std.Io, data: []const u32, lo: u32, hi: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32ClampSum(data, lo, hi);
    const hwy_ref = hwy_u32_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32MaskedClamp(io: std.Io, data: []const u32, lo: u32, hi: u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32MaskedClampSum(data, lo, hi, threshold);
    const hwy_ref = hwy_u32_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedClampSum(data, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedClampSum(data, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Filter(io: std.Io, data: []const u32, threshold: u32, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevU32FilterAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    const zev_ref = algorithm.call(.{ data, threshold });
    const hwy_ref = hwy_u32_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountEq(io: std.Io, data: []const u32, value: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountEq(data, value);
    const hwy_ref = hwy_u32_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkI32CountNe(io: std.Io, data: []const i32, value: i32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevI32CountNe(data, value);
    const hwy_ref = hwy_i32_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_i32_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevI32CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountNe(io: std.Io, data: []const u32, value: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountNe(data, value);
    const hwy_ref = hwy_u32_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountLt(io: std.Io, data: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountLt(data, threshold);
    const hwy_ref = hwy_u32_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountGt(io: std.Io, data: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountGt(data, threshold);
    const hwy_ref = hwy_u32_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountLe(io: std.Io, data: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountLe(data, threshold);
    const hwy_ref = hwy_u32_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountGe(io: std.Io, data: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountGe(data, threshold);
    const hwy_ref = hwy_u32_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountRange(io: std.Io, data: []const u32, lo: u32, hi: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountRange(data, lo, hi);
    const hwy_ref = hwy_u32_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32CountClosedRange(io: std.Io, data: []const u32, lo: u32, hi: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_u32_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Bitmix(io: std.Io, a: []const u32, b: []const u32, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevU32BitmixAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    const zev_ref = algorithm.call(.{ a, b });
    const hwy_ref = hwy_u32_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32MaskedBitmix(io: std.Io, a: []const u32, b: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32MaskedBitmixSum(a, b, threshold);
    const hwy_ref = hwy_u32_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedBitmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedBitmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Shiftmix(io: std.Io, a: []const u32, b: []const u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32ShiftmixSum(a, b);
    const hwy_ref = hwy_u32_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32ShiftmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32ShiftmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Rotmix(io: std.Io, a: []const u32, b: []const u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32RotmixSum(a, b);
    const hwy_ref = hwy_u32_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32RotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32RotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32MaskedRotmix(io: std.Io, a: []const u32, b: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32MaskedRotmixSum(a, b, threshold);
    const hwy_ref = hwy_u32_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedRotmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedRotmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32MaskedShiftmix(io: std.Io, a: []const u32, b: []const u32, threshold: u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32MaskedShiftmixSum(a, b, threshold);
    const hwy_ref = hwy_u32_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedShiftmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32MaskedShiftmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Bitmix(io: std.Io, a: []const u64, b: []const u64, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevU64BitmixAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    const zev_ref = algorithm.call(.{ a, b });
    const hwy_ref = hwy_u64_bitmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_bitmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_bitmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Shiftmix(io: std.Io, a: []const u64, b: []const u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_large_zev = a.len >= 8192;
    const zev_ref = if (use_large_zev) zevU64ShiftmixSumNative8(a, b) else zevU64ShiftmixSum(a, b);
    const hwy_ref = hwy_u64_shiftmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_large_zev) {
                for (0..iterations) |_| zev_acc +%= zevU64ShiftmixSumNative8(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevU64ShiftmixSum(a, b);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_shiftmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_shiftmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_large_zev) {
                for (0..iterations) |_| zev_acc +%= zevU64ShiftmixSumNative8(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevU64ShiftmixSum(a, b);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Rotmix(io: std.Io, a: []const u64, b: []const u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64RotmixSum(a, b);
    const hwy_ref = hwy_u64_rotmix_sum(a.ptr, b.ptr, a.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64RotmixSum(a, b);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_rotmix_sum(a.ptr, b.ptr, a.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_rotmix_sum(a.ptr, b.ptr, a.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64RotmixSum(a, b);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64MaskedRotmix(io: std.Io, a: []const u64, b: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const use_sign_mask = threshold == 0x8000_0000_0000_0000 and a.len < 8192;
    const zev_ref = if (use_sign_mask) zevU64MaskedRotmixSumSignMask(a, b) else zevU64MaskedRotmixSum(a, b, threshold);
    const hwy_ref = hwy_u64_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            if (use_sign_mask) {
                for (0..iterations) |_| zev_acc +%= zevU64MaskedRotmixSumSignMask(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevU64MaskedRotmixSum(a, b, threshold);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_rotmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            if (use_sign_mask) {
                for (0..iterations) |_| zev_acc +%= zevU64MaskedRotmixSumSignMask(a, b);
            } else {
                for (0..iterations) |_| zev_acc +%= zevU64MaskedRotmixSum(a, b, threshold);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64MaskedShiftmix(io: std.Io, a: []const u64, b: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64MaskedShiftmixSum(a, b, threshold);
    const hwy_ref = hwy_u64_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedShiftmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_shiftmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedShiftmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Minmax(io: std.Io, data: []u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64MinmaxSum(data);
    const hwy_ref = hwy_u64_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;
    var salt: u64 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevU64MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_u64_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                hwy_acc +%= hwy_u64_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt & 1;
                salt +%= 1;
                zev_acc +%= zevU64MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64MaskedBitmix(io: std.Io, a: []const u64, b: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64MaskedBitmixSum(a, b, threshold);
    const hwy_ref = hwy_u64_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedBitmixSum(a, b, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_bitmix_sum(a.ptr, b.ptr, a.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedBitmixSum(a, b, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64MaskedMinmax(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64MaskedMinmaxSum(data, threshold);
    const hwy_ref = hwy_u64_masked_minmax_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedMinmaxSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_minmax_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_minmax_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedMinmaxSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Clamp(io: std.Io, data: []const u64, lo: u64, hi: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64ClampSum(data, lo, hi);
    const hwy_ref = hwy_u64_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64MaskedClamp(io: std.Io, data: []const u64, lo: u64, hi: u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64MaskedClampSum(data, lo, hi, threshold);
    const hwy_ref = hwy_u64_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedClampSum(data, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedClampSum(data, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountRange(io: std.Io, data: []const u64, lo: u64, hi: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountRange(data, lo, hi);
    const hwy_ref = hwy_u64_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountClosedRange(io: std.Io, data: []const u64, lo: u64, hi: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_u64_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Filter(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64FilterSum(data, threshold);
    const hwy_ref = hwy_u64_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64MaskedPopcount(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64MaskedPopcountSum(data, threshold);
    const hwy_ref = hwy_u64_masked_popcount_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedPopcountSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_popcount_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_masked_popcount_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64MaskedPopcountSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8Filter(io: std.Io, data: []const u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8FilterSum(data, threshold);
    const hwy_ref = hwy_u8_filter_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8FilterSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_filter_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_filter_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8FilterSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8Clamp(io: std.Io, data: []const u8, lo: u8, hi: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8ClampSum(data, lo, hi);
    const hwy_ref = hwy_u8_clamp_sum(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8ClampSum(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_clamp_sum(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_clamp_sum(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8ClampSum(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8MaskedClamp(io: std.Io, data: []const u8, lo: u8, hi: u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8MaskedClampSum(data, lo, hi, threshold);
    const hwy_ref = hwy_u8_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8MaskedClampSum(data, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_masked_clamp_sum(data.ptr, data.len, lo, hi, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8MaskedClampSum(data, lo, hi, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Popcount(io: std.Io, data: []const u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32PopcountSum(data);
    const hwy_ref = hwy_u32_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32PopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32PopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountEq(io: std.Io, data: []const u64, value: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountEq(data, value);
    const hwy_ref = hwy_u64_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountNe(io: std.Io, data: []const u64, value: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountNe(data, value);
    const hwy_ref = hwy_u64_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}
fn benchmarkU64CountLt(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountLt(data, threshold);
    const hwy_ref = hwy_u64_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountGt(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountGt(data, threshold);
    const hwy_ref = hwy_u64_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountLe(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountLe(data, threshold);
    const hwy_ref = hwy_u64_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64CountGe(io: std.Io, data: []const u64, threshold: u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64CountGe(data, threshold);
    const hwy_ref = hwy_u64_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Popcount(io: std.Io, data: []const u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64PopcountSum(data);
    const hwy_ref = hwy_u64_popcount_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64PopcountSum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_popcount_sum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_popcount_sum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64PopcountSum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountLt(io: std.Io, data: []const u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountLt(data, threshold);
    const hwy_ref = hwy_u8_count_lt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountLt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_lt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_lt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountLt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountEq(io: std.Io, data: []const u8, value: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountEq(data, value);
    const hwy_ref = hwy_u8_count_eq(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountEq(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_eq(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_eq(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountEq(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountNe(io: std.Io, data: []const u8, value: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountNe(data, value);
    const hwy_ref = hwy_u8_count_ne(data.ptr, data.len, value);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountNe(data, value);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_ne(data.ptr, data.len, value);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_ne(data.ptr, data.len, value);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountNe(data, value);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountGt(io: std.Io, data: []const u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountGt(data, threshold);
    const hwy_ref = hwy_u8_count_gt(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountGt(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_gt(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_gt(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountGt(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountLe(io: std.Io, data: []const u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountLe(data, threshold);
    const hwy_ref = hwy_u8_count_le(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountLe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_le(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_le(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountLe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountGe(io: std.Io, data: []const u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountGe(data, threshold);
    const hwy_ref = hwy_u8_count_ge(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountGe(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_ge(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_ge(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountGe(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountRange(io: std.Io, data: []const u8, lo: u8, hi: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountRange(data, lo, hi);
    const hwy_ref = hwy_u8_count_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8CountClosedRange(io: std.Io, data: []const u8, lo: u8, hi: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8CountClosedRange(data, lo, hi);
    const hwy_ref = hwy_u8_count_closed_range(data.ptr, data.len, lo, hi);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountClosedRange(data, lo, hi);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_closed_range(data.ptr, data.len, lo, hi);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_count_closed_range(data.ptr, data.len, lo, hi);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8CountClosedRange(data, lo, hi);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8Reverse(io: std.Io, data: []const u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8ReverseChecksum(data);
    const hwy_ref = hwy_u8_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32Reverse(io: std.Io, data: []const u32, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU32ReverseChecksum(data);
    const hwy_ref = hwy_u32_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU32ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64Reverse(io: std.Io, data: []const u64, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64ReverseChecksum(data);
    const hwy_ref = hwy_u64_reverse_checksum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64ReverseChecksum(data);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_reverse_checksum(data.ptr, data.len);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_reverse_checksum(data.ptr, data.len);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64ReverseChecksum(data);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32GatherStride(io: std.Io, data: []const u32, rows: usize, stride: usize, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevU32GatherStrideAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    const zev_ref = algorithm.call(.{ data, rows, stride });
    const hwy_ref = hwy_u32_gather_stride_sum(data.ptr, rows, stride);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(data, rows, stride);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_gather_stride_sum(data.ptr, rows, stride);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u32_gather_stride_sum(data.ptr, rows, stride);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zev_fn(data, rows, stride);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU64GatherStride(io: std.Io, data: []const u64, rows: usize, stride: usize, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU64GatherStride16Unrolled8(data, rows, stride);
    const hwy_ref = hwy_u64_gather_stride_sum(data.ptr, rows, stride);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64GatherStride16Unrolled8(data, rows, stride);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_gather_stride_sum(data.ptr, rows, stride);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u64_gather_stride_sum(data.ptr, rows, stride);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU64GatherStride16Unrolled8(data, rows, stride);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU32ScatterStride(io: std.Io, data: []const u32, zev_out: []u32, hwy_out: []u32, rows: usize, stride: usize, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevU32ScatterStrideAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = selected.function;
    algorithm.call(.{ data, zev_out, rows, stride });
    hwy_u32_scatter_stride_store(data.ptr, hwy_out.ptr, rows, stride);
    const zev_ref = checksumScatterU32(zev_out, rows, stride);
    const hwy_ref = checksumScatterU32(hwy_out, rows, stride);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;
    const work_out = zev_out;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: usize = 0;
    var hwy_acc: usize = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                zev_fn(data, work_out, rows, stride);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                hwy_u32_scatter_stride_store(data.ptr, work_out.ptr, rows, stride);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                hwy_u32_scatter_stride_store(data.ptr, work_out.ptr, rows, stride);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                zev_fn(data, work_out, rows, stride);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    std.mem.doNotOptimizeAway(checksumScatterU32(work_out, rows, stride));
    std.mem.doNotOptimizeAway(checksumScatterU32(hwy_out, rows, stride));
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8Minmax(io: std.Io, data: []u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8MinmaxSum(data);
    const hwy_ref = hwy_u8_minmax_sum(data.ptr, data.len);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;
    var salt: u8 = 0;
    const mutation_index = data.len - 1;
    const original_value = data[mutation_index];
    defer data[mutation_index] = original_value;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevU8MinmaxSum(data);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_u8_minmax_sum(data.ptr, data.len);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                hwy_acc +%= hwy_u8_minmax_sum(data.ptr, data.len);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                data[mutation_index] = salt;
                salt +%= 1;
                zev_acc +%= zevU8MinmaxSum(data);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8MaskedMinmax(io: std.Io, data: []const u8, threshold: u8, iterations: usize, repeats: usize) !BenchmarkResult {
    const zev_ref = zevU8MaskedMinmaxSum(data, threshold);
    const hwy_ref = hwy_u8_masked_minmax_sum(data.ptr, data.len, threshold);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8MaskedMinmaxSum(data, threshold);
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_masked_minmax_sum(data.ptr, data.len, threshold);
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| hwy_acc +%= hwy_u8_masked_minmax_sum(data.ptr, data.len, threshold);
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| zev_acc +%= zevU8MaskedMinmaxSum(data, threshold);
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn benchmarkU8SatAddBlendStore(io: std.Io, a: []const u8, b: []const u8, zev_out: []u8, hwy_out: []u8, features: zev.DispatchFeatures, iterations: usize, repeats: usize) !BenchmarkResult {
    const algorithm = zevU8SataddBlendStoreAlgorithm(features);
    const selected = algorithm.selected();
    const zev_fn = if (a.len >= 8192) zevU8SataddBlendStoreLarge else selected.function;
    zev_fn(a, b, zev_out);
    hwy_u8_satadd_blend_store(a.ptr, b.ptr, hwy_out.ptr, a.len);
    const zev_ref = checksumU8(zev_out);
    const hwy_ref = checksumU8(hwy_out);
    if (zev_ref != hwy_ref) return error.BenchmarkMismatch;
    const work_out = zev_out;

    var best_zev: i96 = std.math.maxInt(i96);
    var best_hwy: i96 = std.math.maxInt(i96);
    var total_zev: i96 = 0;
    var total_hwy: i96 = 0;
    var zev_acc: u64 = 0;
    var hwy_acc: u64 = 0;

    for (0..repeats) |repeat| {
        if (repeat % 2 == 0) {
            var start = nowNs(io);
            for (0..iterations) |_| {
                zev_fn(a, b, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                hwy_u8_satadd_blend_store(a.ptr, b.ptr, work_out.ptr, a.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;
        } else {
            var start = nowNs(io);
            for (0..iterations) |_| {
                hwy_u8_satadd_blend_store(a.ptr, b.ptr, work_out.ptr, a.len);
                hwy_acc +%= @intFromPtr(work_out.ptr);
            }
            var elapsed = nowNs(io) - start;
            best_hwy = @min(best_hwy, elapsed);
            total_hwy += elapsed;

            start = nowNs(io);
            for (0..iterations) |_| {
                zev_fn(a, b, work_out);
                zev_acc +%= @intFromPtr(work_out.ptr);
            }
            elapsed = nowNs(io) - start;
            best_zev = @min(best_zev, elapsed);
            total_zev += elapsed;
        }
    }

    std.mem.doNotOptimizeAway(zev_acc);
    std.mem.doNotOptimizeAway(hwy_acc);
    std.mem.doNotOptimizeAway(checksumU8(work_out));
    std.mem.doNotOptimizeAway(checksumU8(hwy_out));
    return .{
        .zev_ns = best_zev,
        .highway_ns = best_hwy,
        .zev_total_ns = total_zev,
        .highway_total_ns = total_hwy,
        .zev_value = @floatFromInt(zev_ref),
        .highway_value = @floatFromInt(hwy_ref),
    };
}

fn printResult(out: *std.Io.Writer, name: []const u8, result: BenchmarkResult, iterations: usize) !void {
    return printResultChecked(out, name, result, iterations, 1, 0.0);
}

fn printResultChecked(out: *std.Io.Writer, name: []const u8, result: BenchmarkResult, iterations: usize, repeats: usize, min_ratio: f64) !void {
    const ratio = result.ratio();
    try out.print(
        "{s}: zev_ns/iter={d:.2} highway_ns/iter={d:.2} highway_over_zev={d:.3} zev_avg_ns/iter={d:.2} highway_avg_ns/iter={d:.2} avg_highway_over_zev={d:.3} zev_value={d:.3} highway_value={d:.3}\n",
        .{
            name,
            result.zevNsPerIter(iterations),
            result.highwayNsPerIter(iterations),
            ratio,
            result.zevAvgNsPerIter(iterations, repeats),
            result.highwayAvgNsPerIter(iterations, repeats),
            result.avgRatio(),
            result.zev_value,
            result.highway_value,
        },
    );
    if (min_ratio > 0.0 and ratio < min_ratio) {
        try out.print("benchmark gate failed: {s} highway_over_zev={d:.3} < min_ratio={d:.3}\n", .{ name, ratio, min_ratio });
        return error.BenchmarkRatioBelowThreshold;
    }
}

inline fn shouldRunKernel(only_kernel: ?[]const u8, name: []const u8) bool {
    return if (only_kernel) |only| std.mem.eql(u8, only, name) else true;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: std.Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const out = &stdout_file_writer.interface;
    defer out.flush() catch {};

    var args = init.minimal.args.iterate();
    defer args.deinit();
    _ = args.skip();

    const len = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 1 << 20;
    const iterations = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 20;
    const repeats = if (args.next()) |arg| try std.fmt.parseUnsigned(usize, arg, 10) else 5;
    const min_ratio = if (args.next()) |arg| try std.fmt.parseFloat(f64, arg) else 0.0;
    var only_kernel: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--only")) {
            only_kernel = args.next() orelse return error.InvalidBenchmarkArgument;
        } else if (std.mem.startsWith(u8, arg, "--only=")) {
            only_kernel = arg["--only=".len..];
        } else if (std.mem.eql(u8, arg, "--summary")) {
            _ = args.next() orelse return error.InvalidBenchmarkArgument;
        } else if (std.mem.startsWith(u8, arg, "--summary=")) {
            // Accepted for compatibility with existing benchmark wrapper scripts.
        } else {
            return error.InvalidBenchmarkArgument;
        }
    }
    if (len == 0 or iterations == 0 or repeats == 0) return error.InvalidBenchmarkArgument;
    const gather_stride: usize = 16;
    const gather_rows = len / gather_stride;
    if (gather_rows == 0) return error.InvalidBenchmarkArgument;

    const gpa = init.gpa;
    const a = try gpa.alloc(f32, len);
    defer gpa.free(a);
    const b = try gpa.alloc(f32, len);
    defer gpa.free(b);
    const c = try gpa.alloc(f32, len);
    defer gpa.free(c);
    const a64 = try gpa.alloc(f64, len);
    defer gpa.free(a64);
    const b64 = try gpa.alloc(f64, len);
    defer gpa.free(b64);
    const c64 = try gpa.alloc(f64, len);
    defer gpa.free(c64);
    const sqrt_data64 = try gpa.alloc(f64, len);
    defer gpa.free(sqrt_data64);
    const zev_out64 = try gpa.alloc(f64, len);
    defer gpa.free(zev_out64);
    const hwy_out64 = try gpa.alloc(f64, len);
    defer gpa.free(hwy_out64);
    const sqrt_data = try gpa.alloc(f32, len);
    defer gpa.free(sqrt_data);
    const zev_out = try gpa.alloc(f32, len);
    defer gpa.free(zev_out);
    const hwy_out = try gpa.alloc(f32, len);
    defer gpa.free(hwy_out);
    const data = try gpa.alloc(u32, len);
    defer gpa.free(data);
    const data_b = try gpa.alloc(u32, len);
    defer gpa.free(data_b);
    const data64 = try gpa.alloc(u64, len);
    defer gpa.free(data64);
    const data64_b = try gpa.alloc(u64, len);
    defer gpa.free(data64_b);
    const i64_data = try gpa.alloc(i64, len);
    defer gpa.free(i64_data);
    const i64_b = try gpa.alloc(i64, len);
    defer gpa.free(i64_b);
    const zev_scatter_out = try gpa.alloc(u32, len);
    defer gpa.free(zev_scatter_out);
    const hwy_scatter_out = try gpa.alloc(u32, len);
    defer gpa.free(hwy_scatter_out);
    const zev_u64_scatter_out = try gpa.alloc(u64, len);
    defer gpa.free(zev_u64_scatter_out);
    const hwy_u64_scatter_out = try gpa.alloc(u64, len);
    defer gpa.free(hwy_u64_scatter_out);
    const i8_data = try gpa.alloc(i8, len);
    defer gpa.free(i8_data);
    const i8_b = try gpa.alloc(i8, len);
    defer gpa.free(i8_b);
    const i16_a = try gpa.alloc(i16, len);
    defer gpa.free(i16_a);
    const i16_b = try gpa.alloc(i16, len);
    defer gpa.free(i16_b);
    const u16_a = try gpa.alloc(u16, len);
    defer gpa.free(u16_a);
    const u16_b = try gpa.alloc(u16, len);
    defer gpa.free(u16_b);
    const i32_data = try gpa.alloc(i32, len);
    defer gpa.free(i32_data);
    const i32_b = try gpa.alloc(i32, len);
    defer gpa.free(i32_b);
    const bytes_a = try gpa.alloc(u8, len);
    defer gpa.free(bytes_a);
    const bytes_b = try gpa.alloc(u8, len);
    defer gpa.free(bytes_b);
    const zev_bytes_out = try gpa.alloc(u8, len);
    defer gpa.free(zev_bytes_out);
    const hwy_bytes_out = try gpa.alloc(u8, len);
    defer gpa.free(hwy_bytes_out);

    fillInputs(a, b, c, sqrt_data, data, data_b, bytes_a, bytes_b);
    fillF64Inputs(a64, b64, c64);
    for (sqrt_data, sqrt_data64) |value, *dest| {
        dest.* = @floatCast(value);
    }
    const f64_features: zev.DispatchFeatures = .{
        .native_lanes = zev.Native(f64).lane_count,
        .max_lanes = zev.Fixed(f64, 512).lane_count,
        .prefer_wide = true,
    };
    const f64_selected = zevF64MuladdAlgorithm(f64_features).selected();
    const f64_muladd_route = if (len >= 8192) "fixed1024-large" else f64_selected.name;
    fillI8Inputs(i8_data);
    fillI8RhsInputs(i8_b);
    fillI16Inputs(i16_a, i16_b);
    fillU16Inputs(u16_a, u16_b);
    const i16_features = zev.dispatchFeaturesFromRuntime(i16, io, 1024);
    const i16_selected = zevI16AbsdiffAlgorithm(i16_features).selected();
    fillI32Inputs(i32_data);
    fillI32RhsInputs(i32_b);
    fillU64Inputs(data64, data64_b);
    fillI64Inputs(i64_data);
    fillI64RhsInputs(i64_b);
    const i32_features = zev.dispatchFeaturesFromRuntime(i32, io, 1024);
    const i32_selected = zevI32ClampAlgorithm(i32_features).selected();
    const filter_features = zev.dispatchFeaturesFromRuntime(u32, io, 1024);
    const filter_selected = zevU32FilterAlgorithm(filter_features).selected();
    const bitmix_features = zev.dispatchFeaturesFromRuntime(u32, io, 1024);
    const bitmix_selected = zevU32BitmixAlgorithm(bitmix_features).selected();
    const u64_bitmix_features: zev.DispatchFeatures = .{
        .native_lanes = zev.Native(u64).lane_count,
        .max_lanes = zev.Fixed(u64, 1024).lane_count,
        .prefer_wide = true,
    };
    const u64_bitmix_selected = zevU64BitmixAlgorithm(u64_bitmix_features).selected();
    const stride_features: zev.DispatchFeatures = .{
        .native_lanes = zev.Native(u32).lane_count,
        .max_lanes = zev.Fixed(u32, 1024).lane_count,
        .prefer_wide = gather_stride >= zev.Native(u32).lane_count,
    };
    const gather_selected = zevU32GatherStrideAlgorithm(stride_features).selected();
    const scatter_selected = zevU32ScatterStrideAlgorithm(stride_features).selected();
    const u8_features = zev.dispatchFeaturesFromRuntime(u8, io, 1024);
    const u8_selected = zevU8SataddBlendStoreAlgorithm(u8_features).selected();

    try out.print("zev benchmark backend={s} len={} iterations={} repeats={} min_ratio={d:.3} only={s} target={s} native_lanes(f32/f64/i16/i32/u32/u64/u8)={}/{}/{}/{}/{}/{}/{} fixed_lanes(f32_abs/f32_minmax/f64_muladd/f64_abs/f64_minmax/complex/i16_absdiff/i32_clamp/i32_abs/i32_minmax/u32_bitmix/u64_bitmix/u8_store)={}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}/{}", .{
        bench_options.highway_backend,
        len,
        iterations,
        repeats,
        min_ratio,
        only_kernel orelse "all",
        zev.targetSummary(),
        zev.Native(f32).lane_count,
        zev.Native(f64).lane_count,
        zev.Native(i16).lane_count,
        zev.Native(i32).lane_count,
        zev.Native(u32).lane_count,
        zev.Native(u64).lane_count,
        zev.Native(u8).lane_count,
        zev.Fixed(f32, 1024).lane_count,
        zev.Fixed(f32, 1024).lane_count,
        zev.Fixed(f64, 512).lane_count,
        zev.Fixed(f64, 1024).lane_count,
        zev.Fixed(f64, 1024).lane_count,
        zev.lanesForBits(f32, 1024),
        zev.Fixed(i16, 1024).lane_count,
        zev.Fixed(i32, 1024).lane_count,
        zev.Fixed(i32, 1024).lane_count,
        zev.Fixed(i32, 1024).lane_count,
        zev.Fixed(u32, 1024).lane_count,
        zev.Fixed(u64, 1024).lane_count,
        zev.Fixed(u8, 1024).lane_count,
    });
    try out.print(" f64_dispatch={s} i16_dispatch={s} i32_dispatch={s} filter_dispatch={s} bitmix_dispatch={s} u64_bitmix_dispatch={s} gather_dispatch={s} scatter_dispatch={s} u8_dispatch={s}\n", .{
        f64_muladd_route,
        i16_selected.name,
        i32_selected.name,
        filter_selected.name,
        bitmix_selected.name,
        u64_bitmix_selected.name,
        gather_selected.name,
        scatter_selected.name,
        u8_selected.name,
    });

    var matched_kernels: usize = 0;

    if (shouldRunKernel(only_kernel, "f32_muladd_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_muladd_sum", try benchmarkF32MulAdd(io, a, b, c, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_muladd_store")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_muladd_store", try benchmarkF32MulAddStore(io, a, b, c, zev_out, hwy_out, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_sqrt_store")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_sqrt_store", try benchmarkF32SqrtStore(io, sqrt_data, zev_out, hwy_out, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_sum", try benchmarkF32Sum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_affine_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_affine_sum", try benchmarkF32AffineSum(io, a, 1.25, -0.125, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_positive_affine_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_positive_affine_sum", try benchmarkF32PositiveAffineSum(io, a, 1.25, -0.125, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_negative_affine_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_negative_affine_sum", try benchmarkF32NegativeAffineSum(io, a, 1.25, -0.125, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_abs_sum", try benchmarkF32AbsSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_abs_sum", try benchmarkF32MaskedAbsSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_minmax_sum", try benchmarkF32Minmax(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_clamp_sum", try benchmarkF32ClampSum(io, a, -0.5, 0.75, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_clamp_sum", try benchmarkF32MaskedClampSum(io, a, -0.5, 0.75, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_filter_sum", try benchmarkF32FilterSum(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_positive_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_positive_sum", try benchmarkF32PositiveSum(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_eq", try benchmarkF32CountEq(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_ne", try benchmarkF32CountNe(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_lt", try benchmarkF32CountLt(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_gt", try benchmarkF32CountGt(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_le", try benchmarkF32CountLe(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_ge", try benchmarkF32CountGe(io, a, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_range", try benchmarkF32CountRange(io, a, 0.0, 0.001, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_count_closed_range", try benchmarkF32CountClosedRange(io, a, 0.0, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_dot_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_dot_sum", try benchmarkF32DotSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_dot_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_dot_sum", try benchmarkF32MaskedDotSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_square_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_square_sum", try benchmarkF32SquareSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_cube_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_cube_sum", try benchmarkF32CubeSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_positive_cube_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_positive_cube_sum", try benchmarkF32PositiveCubeSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_negative_cube_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_negative_cube_sum", try benchmarkF32NegativeCubeSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_quartic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_quartic_sum", try benchmarkF32QuarticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_positive_quartic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_positive_quartic_sum", try benchmarkF32PositiveQuarticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_negative_quartic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_negative_quartic_sum", try benchmarkF32NegativeQuarticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_quintic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_quintic_sum", try benchmarkF32QuinticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_positive_quintic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_positive_quintic_sum", try benchmarkF32PositiveQuinticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_sextic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_sextic_sum", try benchmarkF32SexticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_octic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_octic_sum", try benchmarkF32OcticSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_square_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_square_sum", try benchmarkF32MaskedSquareSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_negative_square_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_negative_square_sum", try benchmarkF32NegativeSquareSum(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_squared_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_squared_distance_sum", try benchmarkF32SquaredDistanceSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_squared_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_squared_distance_sum", try benchmarkF32MaskedSquaredDistanceSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_negative_squared_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_negative_squared_distance_sum", try benchmarkF32NegativeSquaredDistanceSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_l1_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_l1_distance_sum", try benchmarkF32L1DistanceSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_l1_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_l1_distance_sum", try benchmarkF32MaskedL1DistanceSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_negative_l1_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_negative_l1_distance_sum", try benchmarkF32NegativeL1DistanceSum(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_cosine_similarity")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_cosine_similarity", try benchmarkF32CosineSimilarity(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_masked_cosine_similarity")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_masked_cosine_similarity", try benchmarkF32MaskedCosineSimilarity(io, a, b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_complex_mul_abs2_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_complex_mul_abs2_sum", try benchmarkF32ComplexMulAbs2(io, a, b, c, sqrt_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f32_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f32_reverse_checksum", try benchmarkF32Reverse(io, a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_muladd_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_muladd_sum", try benchmarkF64MulAdd(io, a64, b64, c64, f64_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_sqrt_store")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_sqrt_store", try benchmarkF64SqrtStore(io, sqrt_data64, zev_out64, hwy_out64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_sum", try benchmarkF64Sum(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_affine_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_affine_sum", try benchmarkF64AffineSum(io, a64, 1.25, -0.125, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_affine_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_affine_sum", try benchmarkF64PositiveAffineSum(io, a64, 1.25, -0.125, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_affine_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_affine_sum", try benchmarkF64NegativeAffineSum(io, a64, 1.25, -0.125, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_abs_sum", try benchmarkF64Abs(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_abs_sum", try benchmarkF64MaskedAbs(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_minmax_sum", try benchmarkF64Minmax(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_clamp_sum", try benchmarkF64Clamp(io, a64, -0.5, 0.75, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_clamp_sum", try benchmarkF64MaskedClamp(io, a64, -0.5, 0.75, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_filter_sum", try benchmarkF64Filter(io, a64, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_sum", try benchmarkF64PositiveSum(io, a64, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_count_ne", try benchmarkF64CountNe(io, a64, 17.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_count_lt", try benchmarkF64CountLt(io, a64, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_count_ge", try benchmarkF64CountGe(io, a64, 0.0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_dot_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_dot_sum", try benchmarkF64Dot(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_dot_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_dot_sum", try benchmarkF64MaskedDot(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_square_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_square_sum", try benchmarkF64Square(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_cube_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_cube_sum", try benchmarkF64Cube(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_cube_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_cube_sum", try benchmarkF64PositiveCube(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_cube_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_cube_sum", try benchmarkF64NegativeCube(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_quartic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_quartic_sum", try benchmarkF64Quartic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_quartic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_quartic_sum", try benchmarkF64PositiveQuartic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_quartic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_quartic_sum", try benchmarkF64NegativeQuartic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_quintic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_quintic_sum", try benchmarkF64Quintic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_quintic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_quintic_sum", try benchmarkF64PositiveQuintic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_sextic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_sextic_sum", try benchmarkF64Sextic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_sextic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_sextic_sum", try benchmarkF64PositiveSextic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_sextic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_sextic_sum", try benchmarkF64NegativeSextic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_octic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_octic_sum", try benchmarkF64Octic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_positive_octic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_positive_octic_sum", try benchmarkF64PositiveOctic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_octic_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_octic_sum", try benchmarkF64NegativeOctic(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_square_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_square_sum", try benchmarkF64MaskedSquare(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_square_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_square_sum", try benchmarkF64NegativeSquare(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_squared_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_squared_distance_sum", try benchmarkF64SquaredDistance(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_squared_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_squared_distance_sum", try benchmarkF64MaskedSquaredDistance(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_negative_squared_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_negative_squared_distance_sum", try benchmarkF64NegativeSquaredDistance(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_l1_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_l1_distance_sum", try benchmarkF64L1Distance(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_l1_distance_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_l1_distance_sum", try benchmarkF64MaskedL1Distance(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_cosine_similarity")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_cosine_similarity", try benchmarkF64CosineSimilarity(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_masked_cosine_similarity")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_masked_cosine_similarity", try benchmarkF64MaskedCosineSimilarity(io, a64, b64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_complex_mul_abs2_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_complex_mul_abs2_sum", try benchmarkF64ComplexMulAbs2(io, a64, b64, c64, sqrt_data64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "f64_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "f64_reverse_checksum", try benchmarkF64Reverse(io, a64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_reverse_checksum", try benchmarkI8Reverse(io, i8_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_minmax_sum", try benchmarkI8Minmax(io, i8_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_masked_minmax_sum", try benchmarkI8MaskedMinmax(io, i8_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_clamp_sum", try benchmarkI8Clamp(io, i8_data, -2, 3, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_masked_clamp_sum", try benchmarkI8MaskedClamp(io, i8_data, -2, 3, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_abs_sum", try benchmarkI8Abs(io, i8_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_masked_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_masked_abs_sum", try benchmarkI8MaskedAbs(io, i8_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_filter_sum", try benchmarkI8Filter(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_absdiff_sum", try benchmarkI8Absdiff(io, i8_data, i8_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_masked_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_masked_absdiff_sum", try benchmarkI8MaskedAbsdiff(io, i8_data, i8_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_eq", try benchmarkI8CountEq(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_ne", try benchmarkI8CountNe(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_lt", try benchmarkI8CountLt(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_gt", try benchmarkI8CountGt(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_le", try benchmarkI8CountLe(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_ge", try benchmarkI8CountGe(io, i8_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_range", try benchmarkI8CountRange(io, i8_data, -2, 2, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i8_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i8_count_closed_range", try benchmarkI8CountClosedRange(io, i8_data, 0, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_absdiff_sum", try benchmarkI16Absdiff(io, i16_a, i16_b, i16_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_abs_sum", try benchmarkI16Abs(io, i16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_abs_sum", try benchmarkI16MaskedAbs(io, i16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_filter_sum", try benchmarkI16Filter(io, i16_a, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_clamp_sum", try benchmarkI16Clamp(io, i16_a, -32, 48, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_clamp_sum", try benchmarkI16MaskedClamp(io, i16_a, -32, 48, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_lt", try benchmarkI16CountLt(io, i16_a, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_eq", try benchmarkI16CountEq(io, i16_a, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_ne", try benchmarkI16CountNe(io, i16_a, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_gt", try benchmarkI16CountGt(io, i16_a, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_le", try benchmarkI16CountLe(io, i16_a, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_ge", try benchmarkI16CountGe(io, i16_a, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_range", try benchmarkI16CountRange(io, i16_a, 0, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_count_closed_range", try benchmarkI16CountClosedRange(io, i16_a, 0, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_reverse_checksum", try benchmarkI16Reverse(io, i16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_minmax_sum", try benchmarkI16Minmax(io, i16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_minmax_sum", try benchmarkI16MaskedMinmax(io, i16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_popcount_sum", try benchmarkI16Popcount(io, i16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_bitmix_sum", try benchmarkI16Bitmix(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_shiftmix_sum", try benchmarkI16Shiftmix(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_rotmix_sum", try benchmarkI16Rotmix(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_bitmix_sum", try benchmarkI16MaskedBitmix(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_rotmix_sum", try benchmarkI16MaskedRotmix(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_shiftmix_sum", try benchmarkI16MaskedShiftmix(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i16_masked_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i16_masked_absdiff_sum", try benchmarkI16MaskedAbsdiff(io, i16_a, i16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_absdiff_sum", try benchmarkU16Absdiff(io, u16_a, u16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_masked_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_masked_absdiff_sum", try benchmarkU16MaskedAbsdiff(io, u16_a, u16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_clamp_sum", try benchmarkU16Clamp(io, u16_a, 512, 1535, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_masked_clamp_sum", try benchmarkU16MaskedClamp(io, u16_a, 512, 1535, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_minmax_sum", try benchmarkU16Minmax(io, u16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_masked_minmax_sum", try benchmarkU16MaskedMinmax(io, u16_a, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_bitmix_sum", try benchmarkU16Bitmix(io, u16_a, u16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_masked_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_masked_bitmix_sum", try benchmarkU16MaskedBitmix(io, u16_a, u16_b, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_shiftmix_sum", try benchmarkU16Shiftmix(io, u16_a, u16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_rotmix_sum", try benchmarkU16Rotmix(io, u16_a, u16_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_masked_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_masked_rotmix_sum", try benchmarkU16MaskedRotmix(io, u16_a, u16_b, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_masked_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_masked_shiftmix_sum", try benchmarkU16MaskedShiftmix(io, u16_a, u16_b, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_popcount_sum", try benchmarkU16Popcount(io, u16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_filter_sum", try benchmarkU16Filter(io, u16_a, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_lt", try benchmarkU16CountLt(io, u16_a, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_eq", try benchmarkU16CountEq(io, u16_a, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_ne", try benchmarkU16CountNe(io, u16_a, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_gt", try benchmarkU16CountGt(io, u16_a, 1023, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_le", try benchmarkU16CountLe(io, u16_a, 1023, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_ge", try benchmarkU16CountGe(io, u16_a, 1024, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_range", try benchmarkU16CountRange(io, u16_a, 512, 1536, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_count_closed_range", try benchmarkU16CountClosedRange(io, u16_a, 512, 1535, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u16_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u16_reverse_checksum", try benchmarkU16Reverse(io, u16_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_absdiff_sum", try benchmarkI32Absdiff(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_absdiff_sum", try benchmarkI32MaskedAbsdiff(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_clamp_sum", try benchmarkI32Clamp(io, i32_data, -512, 768, i32_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_clamp_sum", try benchmarkI32MaskedClamp(io, i32_data, -512, 768, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_abs_sum", try benchmarkI32Abs(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_abs_sum", try benchmarkI32MaskedAbs(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_filter_sum", try benchmarkI32Filter(io, i32_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_reverse_checksum", try benchmarkI32Reverse(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_minmax_sum", try benchmarkI32Minmax(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_minmax_sum", try benchmarkI32MaskedMinmax(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_popcount_sum", try benchmarkI32Popcount(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_popcount_sum", try benchmarkI32MaskedPopcount(io, i32_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_bitmix_sum", try benchmarkI32Bitmix(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_shiftmix_sum", try benchmarkI32Shiftmix(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_rotmix_sum", try benchmarkI32Rotmix(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_bitmix_sum", try benchmarkI32MaskedBitmix(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_rotmix_sum", try benchmarkI32MaskedRotmix(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_masked_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_masked_shiftmix_sum", try benchmarkI32MaskedShiftmix(io, i32_data, i32_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_eq", try benchmarkI32CountEq(io, i32_data, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_ne", try benchmarkI32CountNe(io, i32_data, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_lt", try benchmarkI32CountLt(io, i32_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_gt", try benchmarkI32CountGt(io, i32_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_le", try benchmarkI32CountLe(io, i32_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_ge", try benchmarkI32CountGe(io, i32_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_range", try benchmarkI32CountRange(io, i32_data, 0, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i32_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i32_count_closed_range", try benchmarkI32CountClosedRange(io, i32_data, 0, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_reverse_checksum", try benchmarkI64Reverse(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_absdiff_sum", try benchmarkI64Absdiff(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_absdiff_sum", try benchmarkI64MaskedAbsdiff(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_clamp_sum", try benchmarkI64Clamp(io, i64_data, -512, 768, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_clamp_sum", try benchmarkI64MaskedClamp(io, i64_data, -512, 768, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_abs_sum", try benchmarkI64Abs(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_abs_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_abs_sum", try benchmarkI64MaskedAbs(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_filter_sum", try benchmarkI64Filter(io, i64_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_minmax_sum", try benchmarkI64Minmax(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_minmax_sum", try benchmarkI64MaskedMinmax(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_popcount_sum", try benchmarkI64Popcount(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_popcount_sum", try benchmarkI64MaskedPopcount(io, i64_data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_bitmix_sum", try benchmarkI64Bitmix(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_shiftmix_sum", try benchmarkI64Shiftmix(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_rotmix_sum", try benchmarkI64Rotmix(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_bitmix_sum", try benchmarkI64MaskedBitmix(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_rotmix_sum", try benchmarkI64MaskedRotmix(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_masked_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_masked_shiftmix_sum", try benchmarkI64MaskedShiftmix(io, i64_data, i64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_eq", try benchmarkI64CountEq(io, i64_data, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_ne", try benchmarkI64CountNe(io, i64_data, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_lt", try benchmarkI64CountLt(io, i64_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_gt", try benchmarkI64CountGt(io, i64_data, -1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_le", try benchmarkI64CountLe(io, i64_data, -1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_ge", try benchmarkI64CountGe(io, i64_data, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_range", try benchmarkI64CountRange(io, i64_data, 0, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "i64_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "i64_count_closed_range", try benchmarkI64CountClosedRange(io, i64_data, 0, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_absdiff_sum", try benchmarkU32Absdiff(io, data, data_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_masked_absdiff_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_masked_absdiff_sum", try benchmarkU32MaskedAbsdiff(io, data, data_b, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_minmax_sum", try benchmarkU32Minmax(io, data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_masked_minmax_sum", try benchmarkU32MaskedMinmax(io, data, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_clamp_sum", try benchmarkU32Clamp(io, data, 0x0004_0000, 0x000c_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_masked_clamp_sum", try benchmarkU32MaskedClamp(io, data, 0x0004_0000, 0x000c_0000, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_filter_sum", try benchmarkU32Filter(io, data, 0x0008_0000, filter_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_eq", try benchmarkU32CountEq(io, data, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_ne", try benchmarkU32CountNe(io, data, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_lt", try benchmarkU32CountLt(io, data, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_gt", try benchmarkU32CountGt(io, data, 0x0007_ffff, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_le", try benchmarkU32CountLe(io, data, 0x0007_ffff, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_ge", try benchmarkU32CountGe(io, data, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_range", try benchmarkU32CountRange(io, data, 0, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_count_closed_range", try benchmarkU32CountClosedRange(io, data, 0, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_bitmix_sum", try benchmarkU32Bitmix(io, data, data_b, bitmix_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_masked_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_masked_bitmix_sum", try benchmarkU32MaskedBitmix(io, data, data_b, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_shiftmix_sum", try benchmarkU32Shiftmix(io, data, data_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_rotmix_sum", try benchmarkU32Rotmix(io, data, data_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_masked_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_masked_rotmix_sum", try benchmarkU32MaskedRotmix(io, data, data_b, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_masked_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_masked_shiftmix_sum", try benchmarkU32MaskedShiftmix(io, data, data_b, 0x0008_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_bitmix_sum", try benchmarkU64Bitmix(io, data64, data64_b, u64_bitmix_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_masked_bitmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_masked_bitmix_sum", try benchmarkU64MaskedBitmix(io, data64, data64_b, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_shiftmix_sum", try benchmarkU64Shiftmix(io, data64, data64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_rotmix_sum", try benchmarkU64Rotmix(io, data64, data64_b, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_masked_rotmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_masked_rotmix_sum", try benchmarkU64MaskedRotmix(io, data64, data64_b, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_masked_shiftmix_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_masked_shiftmix_sum", try benchmarkU64MaskedShiftmix(io, data64, data64_b, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_popcount_sum", try benchmarkU32Popcount(io, data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_minmax_sum", try benchmarkU64Minmax(io, data64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_masked_minmax_sum", try benchmarkU64MaskedMinmax(io, data64, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_clamp_sum", try benchmarkU64Clamp(io, data64, 0x0004_0000, 0x000c_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_masked_clamp_sum", try benchmarkU64MaskedClamp(io, data64, 0x0004_0000, 0x000c_0000, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_eq", try benchmarkU64CountEq(io, data64, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_ne", try benchmarkU64CountNe(io, data64, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_lt", try benchmarkU64CountLt(io, data64, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_gt", try benchmarkU64CountGt(io, data64, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_le", try benchmarkU64CountLe(io, data64, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_ge", try benchmarkU64CountGe(io, data64, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_range", try benchmarkU64CountRange(io, data64, 0, 1, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_count_closed_range", try benchmarkU64CountClosedRange(io, data64, 0, 0, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_filter_sum", try benchmarkU64Filter(io, data64, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_popcount_sum", try benchmarkU64Popcount(io, data64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_masked_popcount_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_masked_popcount_sum", try benchmarkU64MaskedPopcount(io, data64, 0x8000_0000_0000_0000, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_filter_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_filter_sum", try benchmarkU8Filter(io, bytes_a, 128, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_clamp_sum", try benchmarkU8Clamp(io, bytes_a, 64, 191, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_masked_clamp_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_masked_clamp_sum", try benchmarkU8MaskedClamp(io, bytes_a, 64, 191, 128, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_lt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_lt", try benchmarkU8CountLt(io, bytes_a, 128, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_eq")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_eq", try benchmarkU8CountEq(io, bytes_a, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_ne")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_ne", try benchmarkU8CountNe(io, bytes_a, 17, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_gt")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_gt", try benchmarkU8CountGt(io, bytes_a, 127, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_le")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_le", try benchmarkU8CountLe(io, bytes_a, 127, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_ge")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_ge", try benchmarkU8CountGe(io, bytes_a, 128, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_range", try benchmarkU8CountRange(io, bytes_a, 64, 192, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_count_closed_range")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_count_closed_range", try benchmarkU8CountClosedRange(io, bytes_a, 64, 191, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_reverse_checksum", try benchmarkU8Reverse(io, bytes_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_reverse_checksum", try benchmarkU32Reverse(io, data, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_reverse_checksum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_reverse_checksum", try benchmarkU64Reverse(io, data64, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_gather_stride_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_gather_stride_sum", try benchmarkU32GatherStride(io, data, gather_rows, gather_stride, stride_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_gather_stride_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_gather_stride_sum", try benchmarkU64GatherStride(io, data64, gather_rows, gather_stride, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u32_scatter_stride_store")) {
        matched_kernels += 1;
        try printResultChecked(out, "u32_scatter_stride_store", try benchmarkU32ScatterStride(io, data, zev_scatter_out, hwy_scatter_out, gather_rows, gather_stride, stride_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u64_scatter_stride_store")) {
        matched_kernels += 1;
        try printResultChecked(out, "u64_scatter_stride_store", try benchmarkU64ScatterStride(io, data64, zev_u64_scatter_out, hwy_u64_scatter_out, gather_rows, gather_stride, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_minmax_sum", try benchmarkU8Minmax(io, bytes_a, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_masked_minmax_sum")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_masked_minmax_sum", try benchmarkU8MaskedMinmax(io, bytes_a, 128, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (shouldRunKernel(only_kernel, "u8_satadd_blend_store")) {
        matched_kernels += 1;
        try printResultChecked(out, "u8_satadd_blend_store", try benchmarkU8SatAddBlendStore(io, bytes_a, bytes_b, zev_bytes_out, hwy_bytes_out, u8_features, iterations, repeats), iterations, repeats, min_ratio);
    }
    if (matched_kernels == 0) {
        try out.print("unknown benchmark kernel: {s}\n", .{only_kernel.?});
        return error.UnknownBenchmarkKernel;
    }
}
