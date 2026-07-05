#include <stdint.h>
#include <stddef.h>

#include "hwy/highway.h"

extern "C" {

float hwy_f32_muladd_sum(const float* a, const float* b, const float* c, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  float total = 0.0f;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto cv = hwy::HWY_NAMESPACE::LoadU(d, c + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::MulAdd(av, bv, cv));
  }
  for (; i < len; ++i) total += a[i] * b[i] + c[i];
  return total;
}

void hwy_f32_muladd_store(const float* a, const float* b, const float* c, float* out, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto cv = hwy::HWY_NAMESPACE::LoadU(d, c + i);
    hwy::HWY_NAMESPACE::StoreU(hwy::HWY_NAMESPACE::MulAdd(av, bv, cv), d, out + i);
  }
  for (; i < len; ++i) out[i] = a[i] * b[i] + c[i];
}

void hwy_f32_sqrt_store(const float* data, float* out, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    hwy::HWY_NAMESPACE::StoreU(hwy::HWY_NAMESPACE::Sqrt(hwy::HWY_NAMESPACE::LoadU(d, data + i)), d, out + i);
  }
  for (; i < len; ++i) out[i] = __builtin_sqrtf(data[i]);
}

void hwy_f64_sqrt_store(const double* data, double* out, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    hwy::HWY_NAMESPACE::StoreU(hwy::HWY_NAMESPACE::Sqrt(hwy::HWY_NAMESPACE::LoadU(d, data + i)), d, out + i);
  }
  for (; i < len; ++i) out[i] = __builtin_sqrt(data[i]);
}

float hwy_f32_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::LoadU(d, data + i));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i];
  return total;
}

float hwy_f32_affine_sum(const float* data, size_t len, float scale, float bias) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto scale_v = hwy::HWY_NAMESPACE::Set(d, scale);
  const auto bias_v = hwy::HWY_NAMESPACE::Set(d, bias);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(
        acc, hwy::HWY_NAMESPACE::MulAdd(hwy::HWY_NAMESPACE::LoadU(d, data + i), scale_v, bias_v));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += __builtin_fmaf(data[i], scale, bias);
  return total;
}

float hwy_f32_positive_affine_sum(const float* data, size_t len, float scale, float bias) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto scale_v = hwy::HWY_NAMESPACE::Set(d, scale);
  const auto bias_v = hwy::HWY_NAMESPACE::Set(d, bias);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto affine = hwy::HWY_NAMESPACE::MulAdd(v, scale_v, bias_v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), affine, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0f) total += __builtin_fmaf(data[i], scale, bias);
  }
  return total;
}

float hwy_f32_negative_affine_sum(const float* data, size_t len, float scale, float bias) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto scale_v = hwy::HWY_NAMESPACE::Set(d, scale);
  const auto bias_v = hwy::HWY_NAMESPACE::Set(d, bias);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto affine = hwy::HWY_NAMESPACE::MulAdd(v, scale_v, bias_v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), affine, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0f) total += __builtin_fmaf(data[i], scale, bias);
  }
  return total;
}

float hwy_f32_abs_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] < 0.0f ? -data[i] : data[i];
  return total;
}

float hwy_f32_masked_abs_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), hwy::HWY_NAMESPACE::Abs(v), zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0f) total += -data[i];
  }
  return total;
}

float hwy_f32_minmax_sum(const float* data, size_t len) {
  if (len == 0) return 0.0f;

  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  float min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  float max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return min_value + max_value;
}

float hwy_f32_clamp_sum(const float* data, size_t len, float lo, float hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  return total;
}

float hwy_f32_masked_clamp_sum(const float* data, size_t len, float lo, float hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), clamped, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0f) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

float hwy_f32_filter_sum(const float* data, size_t len, float threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

float hwy_f32_positive_sum(const float* data, size_t len, float threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, threshold_v), v, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_f32_count_eq(const float* data, size_t len, float value) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_ne(const float* data, size_t len, float value) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_lt(const float* data, size_t len, float threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_gt(const float* data, size_t len, float threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_le(const float* data, size_t len, float threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_ge(const float* data, size_t len, float threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_range(const float* data, size_t len, float lo, float hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_f32_count_closed_range(const float* data, size_t len, float lo, float hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

float hwy_f32_dot_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(
        acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i)));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += a[i] * b[i];
  return total;
}

float hwy_f32_masked_dot_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto product = hwy::HWY_NAMESPACE::Mul(av, bv);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(av, zero), product, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] > 0.0f) total += a[i] * b[i];
  }
  return total;
}

float hwy_f32_square_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(v, v));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] * data[i];
  return total;
}

float hwy_f32_cube_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(v, v), v));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] * data[i] * data[i];
  return total;
}

float hwy_f32_positive_cube_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto cubed = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(v, v), v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), cubed, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0f) total += data[i] * data[i] * data[i];
  }
  return total;
}

float hwy_f32_negative_cube_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto cubed = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(v, v), v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), cubed, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0f) total += data[i] * data[i] * data[i];
  }
  return total;
}

float hwy_f32_quartic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(squared, squared));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float squared = data[i] * data[i];
    total += squared * squared;
  }
  return total;
}

float hwy_f32_positive_quartic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), quartic, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0f) {
      const float squared = data[i] * data[i];
      total += squared * squared;
    }
  }
  return total;
}


float hwy_f32_negative_quartic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), quartic, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0f) {
      const float squared = data[i] * data[i];
      total += squared * squared;
    }
  }
  return total;
}

float hwy_f32_quintic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), v));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float squared = data[i] * data[i];
    total += squared * squared * data[i];
  }
  return total;
}

float hwy_f32_positive_quintic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quintic = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), quintic, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0f) {
      const float squared = data[i] * data[i];
      total += squared * squared * data[i];
    }
  }
  return total;
}

float hwy_f32_sextic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), squared));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float squared = data[i] * data[i];
    total += squared * squared * squared;
  }
  return total;
}

float hwy_f32_octic_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(quartic, quartic));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float squared = data[i] * data[i];
    const float quartic = squared * squared;
    total += quartic * quartic;
  }
  return total;
}

float hwy_f32_masked_square_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), squared, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0f) total += data[i] * data[i];
  }
  return total;
}

float hwy_f32_negative_square_sum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), squared, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0f) total += data[i] * data[i];
  }
  return total;
}

float hwy_f32_squared_distance_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(diff, diff));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float diff = a[i] - b[i];
    total += diff * diff;
  }
  return total;
}

float hwy_f32_masked_squared_distance_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Sub(av, bv);
    const auto squared = hwy::HWY_NAMESPACE::Mul(diff, diff);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(av, zero), squared, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] > 0.0f) {
      const float diff = a[i] - b[i];
      total += diff * diff;
    }
  }
  return total;
}

float hwy_f32_negative_squared_distance_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Sub(av, bv);
    const auto squared = hwy::HWY_NAMESPACE::Mul(diff, diff);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(av, zero), squared, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] < 0.0f) {
      const float diff = a[i] - b[i];
      total += diff * diff;
    }
  }
  return total;
}

float hwy_f32_l1_distance_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Abs(diff));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float diff = a[i] - b[i];
    total += diff < 0.0f ? -diff : diff;
  }
  return total;
}

float hwy_f32_masked_l1_distance_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(av, zero), diff, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] > 0.0f) {
      const float diff = a[i] - b[i];
      total += diff < 0.0f ? -diff : diff;
    }
  }
  return total;
}

float hwy_f32_negative_l1_distance_sum(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(av, zero), diff, zero));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] < 0.0f) {
      const float diff = a[i] - b[i];
      total += diff < 0.0f ? -diff : diff;
    }
  }
  return total;
}

float hwy_f32_cosine_similarity(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto dot = hwy::HWY_NAMESPACE::Zero(d);
  auto a2 = hwy::HWY_NAMESPACE::Zero(d);
  auto b2 = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    dot = hwy::HWY_NAMESPACE::Add(dot, hwy::HWY_NAMESPACE::Mul(av, bv));
    a2 = hwy::HWY_NAMESPACE::Add(a2, hwy::HWY_NAMESPACE::Mul(av, av));
    b2 = hwy::HWY_NAMESPACE::Add(b2, hwy::HWY_NAMESPACE::Mul(bv, bv));
  }
  float dot_total = hwy::HWY_NAMESPACE::ReduceSum(d, dot);
  float a2_total = hwy::HWY_NAMESPACE::ReduceSum(d, a2);
  float b2_total = hwy::HWY_NAMESPACE::ReduceSum(d, b2);
  for (; i < len; ++i) {
    dot_total += a[i] * b[i];
    a2_total += a[i] * a[i];
    b2_total += b[i] * b[i];
  }
  return dot_total / __builtin_sqrtf(a2_total * b2_total);
}

float hwy_f32_masked_cosine_similarity(const float* a, const float* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto dot = zero;
  auto a2 = zero;
  auto b2 = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::Gt(av, zero);
    dot = hwy::HWY_NAMESPACE::Add(dot, hwy::HWY_NAMESPACE::IfThenElse(mask, hwy::HWY_NAMESPACE::Mul(av, bv), zero));
    a2 = hwy::HWY_NAMESPACE::Add(a2, hwy::HWY_NAMESPACE::IfThenElse(mask, hwy::HWY_NAMESPACE::Mul(av, av), zero));
    b2 = hwy::HWY_NAMESPACE::Add(b2, hwy::HWY_NAMESPACE::IfThenElse(mask, hwy::HWY_NAMESPACE::Mul(bv, bv), zero));
  }
  float dot_total = hwy::HWY_NAMESPACE::ReduceSum(d, dot);
  float a2_total = hwy::HWY_NAMESPACE::ReduceSum(d, a2);
  float b2_total = hwy::HWY_NAMESPACE::ReduceSum(d, b2);
  for (; i < len; ++i) {
    if (a[i] > 0.0f) {
      dot_total += a[i] * b[i];
      a2_total += a[i] * a[i];
      b2_total += b[i] * b[i];
    }
  }
  return dot_total / __builtin_sqrtf(a2_total * b2_total);
}

float hwy_f32_complex_mul_abs2_sum(const float* ar, const float* ai, const float* br, const float* bi, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto ar_v = hwy::HWY_NAMESPACE::LoadU(d, ar + i);
    const auto ai_v = hwy::HWY_NAMESPACE::LoadU(d, ai + i);
    const auto br_v = hwy::HWY_NAMESPACE::LoadU(d, br + i);
    const auto bi_v = hwy::HWY_NAMESPACE::LoadU(d, bi + i);
    const auto re = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::Mul(ar_v, br_v), hwy::HWY_NAMESPACE::Mul(ai_v, bi_v));
    const auto im = hwy::HWY_NAMESPACE::Add(hwy::HWY_NAMESPACE::Mul(ar_v, bi_v), hwy::HWY_NAMESPACE::Mul(ai_v, br_v));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Add(hwy::HWY_NAMESPACE::Mul(re, re), hwy::HWY_NAMESPACE::Mul(im, im)));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const float re = ar[i] * br[i] - ai[i] * bi[i];
    const float im = ar[i] * bi[i] + ai[i] * br[i];
    total += re * re + im * im;
  }
  return total;
}

float hwy_f32_reverse_checksum(const float* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<float> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  float total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i];
  return total;
}

double hwy_f64_muladd_sum(const double* a, const double* b, const double* c, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  double total = 0.0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto cv = hwy::HWY_NAMESPACE::LoadU(d, c + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::MulAdd(av, bv, cv));
  }
  for (; i < len; ++i) total += a[i] * b[i] + c[i];
  return total;
}

double hwy_f64_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::LoadU(d, data + i));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i];
  return total;
}

double hwy_f64_affine_sum(const double* data, size_t len, double scale, double bias) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto scale_v = hwy::HWY_NAMESPACE::Set(d, scale);
  const auto bias_v = hwy::HWY_NAMESPACE::Set(d, bias);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(
        acc, hwy::HWY_NAMESPACE::MulAdd(hwy::HWY_NAMESPACE::LoadU(d, data + i), scale_v, bias_v));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += __builtin_fma(data[i], scale, bias);
  return total;
}

double hwy_f64_positive_affine_sum(const double* data, size_t len, double scale, double bias) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto scale_v = hwy::HWY_NAMESPACE::Set(d, scale);
  const auto bias_v = hwy::HWY_NAMESPACE::Set(d, bias);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto affine = hwy::HWY_NAMESPACE::MulAdd(v, scale_v, bias_v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), affine, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) total += __builtin_fma(data[i], scale, bias);
  }
  return total;
}

double hwy_f64_negative_affine_sum(const double* data, size_t len, double scale, double bias) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto scale_v = hwy::HWY_NAMESPACE::Set(d, scale);
  const auto bias_v = hwy::HWY_NAMESPACE::Set(d, bias);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto affine = hwy::HWY_NAMESPACE::MulAdd(v, scale_v, bias_v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), affine, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) total += __builtin_fma(data[i], scale, bias);
  }
  return total;
}

double hwy_f64_abs_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] < 0.0 ? -data[i] : data[i];
  return total;
}

double hwy_f64_masked_abs_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), hwy::HWY_NAMESPACE::Abs(v), zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) total += -data[i];
  }
  return total;
}

double hwy_f64_minmax_sum(const double* data, size_t len) {
  if (len == 0) return 0.0;

  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  double min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  double max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return min_value + max_value;
}

double hwy_f64_clamp_sum(const double* data, size_t len, double lo, double hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  return total;
}

double hwy_f64_masked_clamp_sum(const double* data, size_t len, double lo, double hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), clamped, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

double hwy_f64_filter_sum(const double* data, size_t len, double threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

double hwy_f64_positive_sum(const double* data, size_t len, double threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, threshold_v), v, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_f64_count_ne(const double* data, size_t len, double value) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_f64_count_lt(const double* data, size_t len, double threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_f64_count_ge(const double* data, size_t len, double threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

double hwy_f64_dot_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(
        acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i)));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += a[i] * b[i];
  return total;
}

double hwy_f64_masked_dot_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto product = hwy::HWY_NAMESPACE::Mul(av, bv);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(av, zero), product, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] > 0.0) total += a[i] * b[i];
  }
  return total;
}

double hwy_f64_square_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(v, v));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] * data[i];
  return total;
}

double hwy_f64_cube_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(v, v), v));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i] * data[i] * data[i];
  return total;
}

double hwy_f64_positive_cube_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto cubed = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(v, v), v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), cubed, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) total += data[i] * data[i] * data[i];
  }
  return total;
}

double hwy_f64_negative_cube_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto cubed = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(v, v), v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), cubed, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) total += data[i] * data[i] * data[i];
  }
  return total;
}

double hwy_f64_quartic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(squared, squared));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double squared = data[i] * data[i];
    total += squared * squared;
  }
  return total;
}

double hwy_f64_positive_quartic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), quartic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) {
      const double squared = data[i] * data[i];
      total += squared * squared;
    }
  }
  return total;
}


double hwy_f64_negative_quartic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), quartic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) {
      const double squared = data[i] * data[i];
      total += squared * squared;
    }
  }
  return total;
}

double hwy_f64_quintic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), v));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double squared = data[i] * data[i];
    total += squared * squared * data[i];
  }
  return total;
}

double hwy_f64_positive_quintic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quintic = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), quintic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) {
      const double squared = data[i] * data[i];
      total += squared * squared * data[i];
    }
  }
  return total;
}

double hwy_f64_sextic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), squared));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double squared = data[i] * data[i];
    total += squared * squared * squared;
  }
  return total;
}

double hwy_f64_positive_sextic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto sextic = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), sextic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) {
      const double squared = data[i] * data[i];
      total += squared * squared * squared;
    }
  }
  return total;
}

double hwy_f64_negative_sextic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto sextic = hwy::HWY_NAMESPACE::Mul(hwy::HWY_NAMESPACE::Mul(squared, squared), squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), sextic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) {
      const double squared = data[i] * data[i];
      total += squared * squared * squared;
    }
  }
  return total;
}

double hwy_f64_octic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(quartic, quartic));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double squared = data[i] * data[i];
    const double quartic = squared * squared;
    total += quartic * quartic;
  }
  return total;
}

double hwy_f64_positive_octic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    const auto octic = hwy::HWY_NAMESPACE::Mul(quartic, quartic);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), octic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) {
      const double squared = data[i] * data[i];
      const double quartic = squared * squared;
      total += quartic * quartic;
    }
  }
  return total;
}

double hwy_f64_negative_octic_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    const auto quartic = hwy::HWY_NAMESPACE::Mul(squared, squared);
    const auto octic = hwy::HWY_NAMESPACE::Mul(quartic, quartic);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), octic, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) {
      const double squared = data[i] * data[i];
      const double quartic = squared * squared;
      total += quartic * quartic;
    }
  }
  return total;
}

double hwy_f64_masked_square_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(v, zero), squared, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] > 0.0) total += data[i] * data[i];
  }
  return total;
}

double hwy_f64_negative_square_sum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto squared = hwy::HWY_NAMESPACE::Mul(v, v);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), squared, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (data[i] < 0.0) total += data[i] * data[i];
  }
  return total;
}

double hwy_f64_squared_distance_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Mul(diff, diff));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double diff = a[i] - b[i];
    total += diff * diff;
  }
  return total;
}

double hwy_f64_masked_squared_distance_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Sub(av, bv);
    const auto squared = hwy::HWY_NAMESPACE::Mul(diff, diff);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(av, zero), squared, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] > 0.0) {
      const double diff = a[i] - b[i];
      total += diff * diff;
    }
  }
  return total;
}

double hwy_f64_negative_squared_distance_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Sub(av, bv);
    const auto squared = hwy::HWY_NAMESPACE::Mul(diff, diff);
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(av, zero), squared, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] < 0.0) {
      const double diff = a[i] - b[i];
      total += diff * diff;
    }
  }
  return total;
}

double hwy_f64_l1_distance_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Abs(diff));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double diff = a[i] - b[i];
    total += diff < 0.0 ? -diff : diff;
  }
  return total;
}

double hwy_f64_masked_l1_distance_sum(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto acc = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Gt(av, zero), diff, zero));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    if (a[i] > 0.0) {
      const double diff = a[i] - b[i];
      total += diff < 0.0 ? -diff : diff;
    }
  }
  return total;
}

double hwy_f64_cosine_similarity(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto dot = hwy::HWY_NAMESPACE::Zero(d);
  auto a2 = hwy::HWY_NAMESPACE::Zero(d);
  auto b2 = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    dot = hwy::HWY_NAMESPACE::Add(dot, hwy::HWY_NAMESPACE::Mul(av, bv));
    a2 = hwy::HWY_NAMESPACE::Add(a2, hwy::HWY_NAMESPACE::Mul(av, av));
    b2 = hwy::HWY_NAMESPACE::Add(b2, hwy::HWY_NAMESPACE::Mul(bv, bv));
  }
  double dot_total = hwy::HWY_NAMESPACE::ReduceSum(d, dot);
  double a2_total = hwy::HWY_NAMESPACE::ReduceSum(d, a2);
  double b2_total = hwy::HWY_NAMESPACE::ReduceSum(d, b2);
  for (; i < len; ++i) {
    dot_total += a[i] * b[i];
    a2_total += a[i] * a[i];
    b2_total += b[i] * b[i];
  }
  return dot_total / __builtin_sqrt(a2_total * b2_total);
}

double hwy_f64_masked_cosine_similarity(const double* a, const double* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  auto dot = zero;
  auto a2 = zero;
  auto b2 = zero;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::Gt(av, zero);
    dot = hwy::HWY_NAMESPACE::Add(dot, hwy::HWY_NAMESPACE::IfThenElse(mask, hwy::HWY_NAMESPACE::Mul(av, bv), zero));
    a2 = hwy::HWY_NAMESPACE::Add(a2, hwy::HWY_NAMESPACE::IfThenElse(mask, hwy::HWY_NAMESPACE::Mul(av, av), zero));
    b2 = hwy::HWY_NAMESPACE::Add(b2, hwy::HWY_NAMESPACE::IfThenElse(mask, hwy::HWY_NAMESPACE::Mul(bv, bv), zero));
  }
  double dot_total = hwy::HWY_NAMESPACE::ReduceSum(d, dot);
  double a2_total = hwy::HWY_NAMESPACE::ReduceSum(d, a2);
  double b2_total = hwy::HWY_NAMESPACE::ReduceSum(d, b2);
  for (; i < len; ++i) {
    if (a[i] > 0.0) {
      dot_total += a[i] * b[i];
      a2_total += a[i] * a[i];
      b2_total += b[i] * b[i];
    }
  }
  return dot_total / __builtin_sqrt(a2_total * b2_total);
}

double hwy_f64_complex_mul_abs2_sum(const double* ar, const double* ai, const double* br, const double* bi, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto ar_v = hwy::HWY_NAMESPACE::LoadU(d, ar + i);
    const auto ai_v = hwy::HWY_NAMESPACE::LoadU(d, ai + i);
    const auto br_v = hwy::HWY_NAMESPACE::LoadU(d, br + i);
    const auto bi_v = hwy::HWY_NAMESPACE::LoadU(d, bi + i);
    const auto re = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::Mul(ar_v, br_v), hwy::HWY_NAMESPACE::Mul(ai_v, bi_v));
    const auto im = hwy::HWY_NAMESPACE::Add(hwy::HWY_NAMESPACE::Mul(ar_v, bi_v), hwy::HWY_NAMESPACE::Mul(ai_v, br_v));
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Add(hwy::HWY_NAMESPACE::Mul(re, re), hwy::HWY_NAMESPACE::Mul(im, im)));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) {
    const double re = ar[i] * br[i] - ai[i] * bi[i];
    const double im = ar[i] * bi[i] + ai[i] * br[i];
    total += re * re + im * im;
  }
  return total;
}

double hwy_f64_reverse_checksum(const double* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<double> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto acc = hwy::HWY_NAMESPACE::Zero(d);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    acc = hwy::HWY_NAMESPACE::Add(acc, hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  double total = hwy::HWY_NAMESPACE::ReduceSum(d, acc);
  for (; i < len; ++i) total += data[i];
  return total;
}

int64_t hwy_i8_reverse_checksum(const int8_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

int64_t hwy_i8_minmax_sum(const int8_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  int8_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int8_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return static_cast<int64_t>(min_value) + static_cast<int64_t>(max_value);
}

int64_t hwy_i8_masked_minmax_sum(const int8_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, static_cast<int8_t>(INT8_MAX));
  const auto max_sentinel = hwy::HWY_NAMESPACE::Set(d, static_cast<int8_t>(INT8_MIN));
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, zero);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  int8_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int8_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < 0) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == INT8_MAX) return 0;
  return static_cast<int64_t>(min_value) + static_cast<int64_t>(max_value);
}

int64_t hwy_i8_clamp_sum(const int8_t* data, size_t len, int8_t lo, int8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, clamped);
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

int64_t hwy_i8_masked_clamp_sum(const int8_t* data, size_t len, int8_t lo, int8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

int64_t hwy_i8_abs_sum(const int8_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += data[i] < 0 ? -static_cast<int64_t>(data[i]) : static_cast<int64_t>(data[i]);
  return total;
}

int64_t hwy_i8_masked_abs_sum(const int8_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), hwy::HWY_NAMESPACE::Abs(v), zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += -static_cast<int64_t>(data[i]);
  }
  return total;
}

int64_t hwy_i8_filter_sum(const int8_t* data, size_t len, int8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_i8_absdiff_sum(const int8_t* a, const int8_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv)));
  }
  for (; i < len; ++i) {
    const int16_t diff = static_cast<int16_t>(a[i]) - static_cast<int16_t>(b[i]);
    total += static_cast<uint16_t>(diff < 0 ? -diff : diff);
  }
  return total;
}

uint64_t hwy_i8_masked_absdiff_sum(const int8_t* a, const int8_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(av, zero), hwy::HWY_NAMESPACE::Gt(bv, zero));
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(mask, diff, zero));
  }
  for (; i < len; ++i) {
    if (a[i] > 0 && b[i] > 0) {
      const int16_t diff = static_cast<int16_t>(a[i]) - static_cast<int16_t>(b[i]);
      total += static_cast<uint16_t>(diff < 0 ? -diff : diff);
    }
  }
  return total;
}

uint64_t hwy_i8_count_eq(const int8_t* data, size_t len, int8_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_ne(const int8_t* data, size_t len, int8_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_lt(const int8_t* data, size_t len, int8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_gt(const int8_t* data, size_t len, int8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_le(const int8_t* data, size_t len, int8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_ge(const int8_t* data, size_t len, int8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_range(const int8_t* data, size_t len, int8_t lo, int8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, static_cast<int8_t>(lo - 1));
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_i8_count_closed_range(const int8_t* data, size_t len, int8_t lo, int8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

uint64_t hwy_i16_absdiff_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv)));
  }
  for (; i < len; ++i) {
    const int32_t diff = static_cast<int32_t>(a[i]) - static_cast<int32_t>(b[i]);
    total += static_cast<uint32_t>(diff < 0 ? -diff : diff);
  }
  return total;
}

uint64_t hwy_i16_masked_absdiff_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(av, zero), hwy::HWY_NAMESPACE::Gt(bv, zero));
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(mask, diff, zero));
  }
  for (; i < len; ++i) {
    if (a[i] > 0 && b[i] > 0) {
      const int32_t diff = static_cast<int32_t>(a[i]) - static_cast<int32_t>(b[i]);
      total += static_cast<uint32_t>(diff < 0 ? -diff : diff);
    }
  }
  return total;
}

int64_t hwy_i16_abs_sum(const int16_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += data[i] < 0 ? -static_cast<int64_t>(data[i]) : static_cast<int64_t>(data[i]);
  return total;
}

int64_t hwy_i16_masked_abs_sum(const int16_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), hwy::HWY_NAMESPACE::Abs(v), zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += -static_cast<int64_t>(data[i]);
  }
  return total;
}

int64_t hwy_i16_filter_sum(const int16_t* data, size_t len, int16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

int64_t hwy_i16_clamp_sum(const int16_t* data, size_t len, int16_t lo, int16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

int64_t hwy_i16_masked_clamp_sum(const int16_t* data, size_t len, int16_t lo, int16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_i16_count_lt(const int16_t* data, size_t len, int16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_eq(const int16_t* data, size_t len, int16_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_ne(const int16_t* data, size_t len, int16_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_gt(const int16_t* data, size_t len, int16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_le(const int16_t* data, size_t len, int16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_ge(const int16_t* data, size_t len, int16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_range(const int16_t* data, size_t len, int16_t lo, int16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, static_cast<int16_t>(lo - 1));
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_i16_count_closed_range(const int16_t* data, size_t len, int16_t lo, int16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

int64_t hwy_i16_reverse_checksum(const int16_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

int64_t hwy_i16_minmax_sum(const int16_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  int16_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int16_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return static_cast<int64_t>(min_value) + static_cast<int64_t>(max_value);
}

int64_t hwy_i16_masked_minmax_sum(const int16_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, static_cast<int16_t>(INT16_MAX));
  const auto max_sentinel = hwy::HWY_NAMESPACE::Set(d, static_cast<int16_t>(INT16_MIN));
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, zero);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  int16_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int16_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < 0) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == INT16_MAX) return 0;
  return static_cast<int64_t>(min_value) + static_cast<int64_t>(max_value);
}

uint64_t hwy_i16_popcount_sum(const int16_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto bits = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::PopulationCount(bits));
  }
  for (; i < len; ++i) total += static_cast<uint32_t>(__builtin_popcount(static_cast<unsigned int>(static_cast<uint16_t>(data[i]))));
  return total;
}

uint64_t hwy_i16_bitmix_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x07ff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    total += (static_cast<uint16_t>(a[i]) ^ static_cast<uint16_t>(b[i])) & 0x07ffu;
  }
  return total;
}

uint64_t hwy_i16_shiftmix_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x07ff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    total += ((static_cast<uint16_t>(a[i]) << 3) ^ (static_cast<uint16_t>(b[i]) >> 5)) & 0x07ffu;
  }
  return total;
}

uint64_t hwy_i16_rotmix_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x07ff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    const uint16_t av = static_cast<uint16_t>(a[i]);
    const uint16_t bv = static_cast<uint16_t>(b[i]);
    const uint16_t ar = static_cast<uint16_t>((av << 5) | (av >> 11));
    const uint16_t br = static_cast<uint16_t>((bv >> 7) | static_cast<uint16_t>(bv << 9));
    total += (ar ^ br) & 0x07ffu;
  }
  return total;
}

uint64_t hwy_i16_masked_bitmix_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x07ff));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x8000u));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      total += (static_cast<uint16_t>(a[i]) ^ static_cast<uint16_t>(b[i])) & 0x07ffu;
    }
  }
  return total;
}

uint64_t hwy_i16_masked_rotmix_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x07ff));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x8000u));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      const uint16_t av = static_cast<uint16_t>(a[i]);
      const uint16_t bv = static_cast<uint16_t>(b[i]);
      const uint16_t ar = static_cast<uint16_t>((av << 5) | (av >> 11));
      const uint16_t br = static_cast<uint16_t>((bv >> 7) | static_cast<uint16_t>(bv << 9));
      total += (ar ^ br) & 0x07ffu;
    }
  }
  return total;
}

uint64_t hwy_i16_masked_shiftmix_sum(const int16_t* a, const int16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int16_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x07ff));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint16_t>(0x8000u));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      total += ((static_cast<uint16_t>(a[i]) << 3) ^ (static_cast<uint16_t>(b[i]) >> 5)) & 0x07ffu;
    }
  }
  return total;
}

uint64_t hwy_u16_absdiff_sum(const uint16_t* a, const uint16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::Max(av, bv), hwy::HWY_NAMESPACE::Min(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, diff);
  }
  for (; i < len; ++i) total += a[i] > b[i] ? a[i] - b[i] : b[i] - a[i];
  return total;
}

uint64_t hwy_u16_masked_absdiff_sum(const uint16_t* a, const uint16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(1024));
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold), hwy::HWY_NAMESPACE::Lt(bv, threshold));
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::Max(av, bv), hwy::HWY_NAMESPACE::Min(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(mask, diff, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 1024 && b[i] < 1024) total += a[i] > b[i] ? a[i] - b[i] : b[i] - a[i];
  }
  return total;
}

uint64_t hwy_u16_clamp_sum(const uint16_t* data, size_t len, uint16_t lo, uint16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u16_masked_clamp_sum(const uint16_t* data, size_t len, uint16_t lo, uint16_t hi, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u16_minmax_sum(const uint16_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  uint16_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint16_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return static_cast<uint64_t>(min_value) + static_cast<uint64_t>(max_value);
}

uint64_t hwy_u16_masked_minmax_sum(const uint16_t* data, size_t len, uint16_t threshold) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(UINT16_MAX));
  const auto max_sentinel = hwy::HWY_NAMESPACE::Zero(d);
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, threshold_v);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  uint16_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint16_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < threshold) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == UINT16_MAX) return 0;
  return static_cast<uint64_t>(min_value) + static_cast<uint64_t>(max_value);
}

uint64_t hwy_u16_bitmix_sum(const uint16_t* a, const uint16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(0x07ff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i)), mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) total += (a[i] ^ b[i]) & 0x07ffu;
  return total;
}

uint64_t hwy_u16_masked_bitmix_sum(const uint16_t* a, const uint16_t* b, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(0x07ff));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += (a[i] ^ b[i]) & 0x07ffu;
  }
  return total;
}

uint64_t hwy_u16_shiftmix_sum(const uint16_t* a, const uint16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(0x07ff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x07ffu;
  return total;
}

uint64_t hwy_u16_rotmix_sum(const uint16_t* a, const uint16_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(0x07ff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) {
    const uint16_t ar = static_cast<uint16_t>((static_cast<uint16_t>(a[i] << 5)) | (a[i] >> 11));
    const uint16_t br = static_cast<uint16_t>((b[i] >> 7) | static_cast<uint16_t>(b[i] << 9));
    total += (ar ^ br) & 0x07ffu;
  }
  return total;
}

uint64_t hwy_u16_masked_rotmix_sum(const uint16_t* a, const uint16_t* b, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(0x07ff));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) {
      const uint16_t ar = static_cast<uint16_t>((static_cast<uint16_t>(a[i] << 5)) | (a[i] >> 11));
      const uint16_t br = static_cast<uint16_t>((b[i] >> 7) | static_cast<uint16_t>(b[i] << 9));
      total += (ar ^ br) & 0x07ffu;
    }
  }
  return total;
}

uint64_t hwy_u16_masked_shiftmix_sum(const uint16_t* a, const uint16_t* b, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(0x07ff));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x07ffu;
  }
  return total;
}

uint64_t hwy_u16_popcount_sum(const uint16_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::PopulationCount(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += static_cast<uint32_t>(__builtin_popcount(static_cast<unsigned int>(data[i])));
  return total;
}

uint64_t hwy_u16_filter_sum(const uint16_t* data, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto selected = hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, selected);
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_u16_count_lt(const uint16_t* data, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_eq(const uint16_t* data, size_t len, uint16_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_ne(const uint16_t* data, size_t len, uint16_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_gt(const uint16_t* data, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_le(const uint16_t* data, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_ge(const uint16_t* data, size_t len, uint16_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_range(const uint16_t* data, size_t len, uint16_t lo, uint16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(lo - 1));
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_u16_count_closed_range(const uint16_t* data, size_t len, uint16_t lo, uint16_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, static_cast<uint16_t>(lo - 1));
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

uint64_t hwy_u16_reverse_checksum(const uint16_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint16_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

uint64_t hwy_i32_absdiff_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv)));
  }
  for (; i < len; ++i) {
    const int64_t diff = static_cast<int64_t>(a[i]) - static_cast<int64_t>(b[i]);
    total += static_cast<uint64_t>(diff < 0 ? -diff : diff);
  }
  return total;
}

uint64_t hwy_i32_masked_absdiff_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(av, zero), hwy::HWY_NAMESPACE::Gt(bv, zero));
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(mask, diff, zero));
  }
  for (; i < len; ++i) {
    if (a[i] > 0 && b[i] > 0) {
      const int64_t diff = static_cast<int64_t>(a[i]) - static_cast<int64_t>(b[i]);
      total += static_cast<uint64_t>(diff < 0 ? -diff : diff);
    }
  }
  return total;
}

int64_t hwy_i32_clamp_sum(const int32_t* data, size_t len, int32_t lo, int32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  for (; i < len; ++i) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  return total;
}

int64_t hwy_i32_masked_clamp_sum(const int32_t* data, size_t len, int32_t lo, int32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

int64_t hwy_i32_abs_sum(const int32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += data[i] < 0 ? -static_cast<int64_t>(data[i]) : static_cast<int64_t>(data[i]);
  return total;
}

int64_t hwy_i32_masked_abs_sum(const int32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), hwy::HWY_NAMESPACE::Abs(v), zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += -static_cast<int64_t>(data[i]);
  }
  return total;
}

int64_t hwy_i32_filter_sum(const int32_t* data, size_t len, int32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

int64_t hwy_i32_reverse_checksum(const int32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

int64_t hwy_i32_minmax_sum(const int32_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  int32_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int32_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return static_cast<int64_t>(min_value) + static_cast<int64_t>(max_value);
}

int64_t hwy_i32_masked_minmax_sum(const int32_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, INT32_MAX);
  const auto max_sentinel = hwy::HWY_NAMESPACE::Set(d, INT32_MIN);
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, zero);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  int32_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int32_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < 0) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == INT32_MAX) return 0;
  return static_cast<int64_t>(min_value) + static_cast<int64_t>(max_value);
}

uint64_t hwy_i32_popcount_sum(const int32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto bits = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::PopulationCount(bits));
  }
  for (; i < len; ++i) total += static_cast<uint32_t>(__builtin_popcount(static_cast<uint32_t>(data[i])));
  return total;
}

uint64_t hwy_i32_masked_popcount_sum(const int32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x80000000u));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto bits = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, data + i));
    const auto selected = hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bits, sign_bit), zero);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, hwy::HWY_NAMESPACE::PopulationCount(bits), zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += static_cast<uint32_t>(__builtin_popcount(static_cast<uint32_t>(data[i])));
  }
  return total;
}

uint64_t hwy_i32_count_eq(const int32_t* data, size_t len, int32_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_ne(const int32_t* data, size_t len, int32_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_lt(const int32_t* data, size_t len, int32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_gt(const int32_t* data, size_t len, int32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_le(const int32_t* data, size_t len, int32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_ge(const int32_t* data, size_t len, int32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_range(const int32_t* data, size_t len, int32_t lo, int32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, lo - 1);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_i32_count_closed_range(const int32_t* data, size_t len, int32_t lo, int32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

int64_t hwy_i64_reverse_checksum(const int64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

uint64_t hwy_i64_absdiff_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv)));
  }
  for (; i < len; ++i) {
    const int64_t diff = a[i] - b[i];
    total += static_cast<uint64_t>(diff < 0 ? -diff : diff);
  }
  return total;
}

uint64_t hwy_i64_masked_absdiff_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(av, zero), hwy::HWY_NAMESPACE::Gt(bv, zero));
    const auto diff = hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::Sub(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(mask, diff, zero));
  }
  for (; i < len; ++i) {
    if (a[i] > 0 && b[i] > 0) {
      const int64_t diff = a[i] - b[i];
      total += static_cast<uint64_t>(diff < 0 ? -diff : diff);
    }
  }
  return total;
}

int64_t hwy_i64_clamp_sum(const int64_t* data, size_t len, int64_t lo, int64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

int64_t hwy_i64_masked_clamp_sum(const int64_t* data, size_t len, int64_t lo, int64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

int64_t hwy_i64_abs_sum(const int64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Abs(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += data[i] < 0 ? -data[i] : data[i];
  return total;
}

int64_t hwy_i64_masked_abs_sum(const int64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, zero), hwy::HWY_NAMESPACE::Abs(v), zero));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += -data[i];
  }
  return total;
}

int64_t hwy_i64_filter_sum(const int64_t* data, size_t len, int64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  int64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

int64_t hwy_i64_minmax_sum(const int64_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  int64_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int64_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return min_value + max_value;
}

int64_t hwy_i64_masked_minmax_sum(const int64_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, INT64_MAX);
  const auto max_sentinel = hwy::HWY_NAMESPACE::Set(d, INT64_MIN);
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, zero);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  int64_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  int64_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < 0) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == INT64_MAX) return 0;
  return min_value + max_value;
}

uint64_t hwy_i64_popcount_sum(const int64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto bits = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::PopulationCount(bits));
  }
  for (; i < len; ++i) total += static_cast<uint32_t>(__builtin_popcountll(static_cast<uint64_t>(data[i])));
  return total;
}

uint64_t hwy_i64_masked_popcount_sum(const int64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto zero_u = hwy::HWY_NAMESPACE::Zero(du);
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x8000000000000000ull));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(di, data + i);
    const auto bits = hwy::HWY_NAMESPACE::BitCast(du, v);
    const auto selected = hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bits, sign_bit), zero_u);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, hwy::HWY_NAMESPACE::PopulationCount(bits), zero_u));
  }
  for (; i < len; ++i) {
    if (data[i] < 0) total += static_cast<uint32_t>(__builtin_popcountll(static_cast<uint64_t>(data[i])));
  }
  return total;
}

uint64_t hwy_i64_bitmix_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x0000ffffffffffffULL));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    total += (static_cast<uint64_t>(a[i]) ^ static_cast<uint64_t>(b[i])) & 0x0000ffffffffffffULL;
  }
  return total;
}

uint64_t hwy_i64_shiftmix_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x0000ffffffffffffULL));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    total += ((static_cast<uint64_t>(a[i]) << 3) ^ (static_cast<uint64_t>(b[i]) >> 5)) & 0x0000ffffffffffffULL;
  }
  return total;
}

uint64_t hwy_i64_rotmix_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x0000ffffffffffffULL));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    const uint64_t av = static_cast<uint64_t>(a[i]);
    const uint64_t bv = static_cast<uint64_t>(b[i]);
    const uint64_t ar = (av << 5) | (av >> 59);
    const uint64_t br = (bv >> 7) | (bv << 57);
    total += (ar ^ br) & 0x0000ffffffffffffULL;
  }
  return total;
}

uint64_t hwy_i64_masked_bitmix_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x0000ffffffffffffULL));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x8000000000000000ULL));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      total += (static_cast<uint64_t>(a[i]) ^ static_cast<uint64_t>(b[i])) & 0x0000ffffffffffffULL;
    }
  }
  return total;
}

uint64_t hwy_i64_masked_rotmix_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x0000ffffffffffffULL));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x8000000000000000ULL));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      const uint64_t av = static_cast<uint64_t>(a[i]);
      const uint64_t bv = static_cast<uint64_t>(b[i]);
      const uint64_t ar = (av << 5) | (av >> 59);
      const uint64_t br = (bv >> 7) | (bv << 57);
      total += (ar ^ br) & 0x0000ffffffffffffULL;
    }
  }
  return total;
}

uint64_t hwy_i64_masked_shiftmix_sum(const int64_t* a, const int64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x0000ffffffffffffULL));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint64_t>(0x8000000000000000ULL));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      total += ((static_cast<uint64_t>(a[i]) << 3) ^ (static_cast<uint64_t>(b[i]) >> 5)) & 0x0000ffffffffffffULL;
    }
  }
  return total;
}

uint64_t hwy_i64_count_eq(const int64_t* data, size_t len, int64_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_ne(const int64_t* data, size_t len, int64_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_lt(const int64_t* data, size_t len, int64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_gt(const int64_t* data, size_t len, int64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_le(const int64_t* data, size_t len, int64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_ge(const int64_t* data, size_t len, int64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_range(const int64_t* data, size_t len, int64_t lo, int64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, lo - 1);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_i64_count_closed_range(const int64_t* data, size_t len, int64_t lo, int64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<int64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

uint64_t hwy_u32_minmax_sum(const uint32_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  uint32_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint32_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return static_cast<uint64_t>(min_value) + static_cast<uint64_t>(max_value);
}

uint64_t hwy_u32_masked_minmax_sum(const uint32_t* data, size_t len, uint32_t threshold) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, UINT32_MAX);
  const auto max_sentinel = hwy::HWY_NAMESPACE::Zero(d);
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, threshold_v);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  uint32_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint32_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < threshold) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == UINT32_MAX) return 0;
  return static_cast<uint64_t>(min_value) + static_cast<uint64_t>(max_value);
}

uint64_t hwy_u32_absdiff_sum(const uint32_t* a, const uint32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::Max(av, bv), hwy::HWY_NAMESPACE::Min(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, diff);
  }
  for (; i < len; ++i) total += a[i] > b[i] ? a[i] - b[i] : b[i] - a[i];
  return total;
}

uint64_t hwy_u32_masked_absdiff_sum(const uint32_t* a, const uint32_t* b, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mask = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto diff = hwy::HWY_NAMESPACE::Sub(hwy::HWY_NAMESPACE::Max(av, bv), hwy::HWY_NAMESPACE::Min(av, bv));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(mask, diff, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += a[i] > b[i] ? a[i] - b[i] : b[i] - a[i];
  }
  return total;
}

uint64_t hwy_u32_clamp_sum(const uint32_t* data, size_t len, uint32_t lo, uint32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u32_masked_clamp_sum(const uint32_t* data, size_t len, uint32_t lo, uint32_t hi, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u32_filter_sum(const uint32_t* data, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto selected = hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, selected);
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_u32_count_eq(const uint32_t* data, size_t len, uint32_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_ne(const uint32_t* data, size_t len, uint32_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_lt(const uint32_t* data, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_gt(const uint32_t* data, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_le(const uint32_t* data, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_ge(const uint32_t* data, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_range(const uint32_t* data, size_t len, uint32_t lo, uint32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_u32_count_closed_range(const uint32_t* data, size_t len, uint32_t lo, uint32_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

uint64_t hwy_u32_bitmix_sum(const uint32_t* a, const uint32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint32_t>(0x000fffff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i)), mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) total += (a[i] ^ b[i]) & 0x000fffffu;
  return total;
}

uint64_t hwy_i32_bitmix_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x000fffff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    total += (static_cast<uint32_t>(a[i]) ^ static_cast<uint32_t>(b[i])) & 0x000fffffu;
  }
  return total;
}

uint64_t hwy_i32_shiftmix_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x000fffff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    total += ((static_cast<uint32_t>(a[i]) << 3) ^ (static_cast<uint32_t>(b[i]) >> 5)) & 0x000fffffu;
  }
  return total;
}

uint64_t hwy_i32_rotmix_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x000fffff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, mixed);
  }
  for (; i < len; ++i) {
    const uint32_t av = static_cast<uint32_t>(a[i]);
    const uint32_t bv = static_cast<uint32_t>(b[i]);
    const uint32_t ar = (av << 5) | (av >> 27);
    const uint32_t br = (bv >> 7) | (bv << 25);
    total += (ar ^ br) & 0x000fffffu;
  }
  return total;
}

uint64_t hwy_i32_masked_bitmix_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x000fffff));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x80000000u));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      total += (static_cast<uint32_t>(a[i]) ^ static_cast<uint32_t>(b[i])) & 0x000fffffu;
    }
  }
  return total;
}

uint64_t hwy_i32_masked_rotmix_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x000fffff));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x80000000u));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      const uint32_t av = static_cast<uint32_t>(a[i]);
      const uint32_t bv = static_cast<uint32_t>(b[i]);
      const uint32_t ar = (av << 5) | (av >> 27);
      const uint32_t br = (bv >> 7) | (bv << 25);
      total += (ar ^ br) & 0x000fffffu;
    }
  }
  return total;
}

uint64_t hwy_i32_masked_shiftmix_sum(const int32_t* a, const int32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<int32_t> di;
  const hwy::HWY_NAMESPACE::RebindToUnsigned<decltype(di)> du;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(di);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x000fffff));
  const auto sign_bit = hwy::HWY_NAMESPACE::Set(du, static_cast<uint32_t>(0x80000000u));
  const auto zero = hwy::HWY_NAMESPACE::Zero(du);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, a + i));
    const auto bv = hwy::HWY_NAMESPACE::BitCast(du, hwy::HWY_NAMESPACE::LoadU(di, b + i));
    const auto selected = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(av, sign_bit), zero),
        hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::And(bv, sign_bit), zero));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(du, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < 0 && b[i] < 0) {
      total += ((static_cast<uint32_t>(a[i]) << 3) ^ (static_cast<uint32_t>(b[i]) >> 5)) & 0x000fffffu;
    }
  }
  return total;
}

uint64_t hwy_u32_masked_bitmix_sum(const uint32_t* a, const uint32_t* b, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint32_t>(0x000fffff));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += (a[i] ^ b[i]) & 0x000fffffu;
  }
  return total;
}

uint64_t hwy_u32_shiftmix_sum(const uint32_t* a, const uint32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint32_t>(0x000fffff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x000fffffu;
  return total;
}

uint64_t hwy_u32_rotmix_sum(const uint32_t* a, const uint32_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint32_t>(0x000fffff));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) {
    const uint32_t ar = (a[i] << 5) | (a[i] >> 27);
    const uint32_t br = (b[i] >> 7) | (b[i] << 25);
    total += (ar ^ br) & 0x000fffffu;
  }
  return total;
}

uint64_t hwy_u32_masked_rotmix_sum(const uint32_t* a, const uint32_t* b, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint32_t>(0x000fffff));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) {
      const uint32_t ar = (a[i] << 5) | (a[i] >> 27);
      const uint32_t br = (b[i] >> 7) | (b[i] << 25);
      total += (ar ^ br) & 0x000fffffu;
    }
  }
  return total;
}

uint64_t hwy_u32_masked_shiftmix_sum(const uint32_t* a, const uint32_t* b, size_t len, uint32_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint32_t>(0x000fffff));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x000fffffu;
  }
  return total;
}

uint64_t hwy_u32_popcount_sum(const uint32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::PopulationCount(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += static_cast<uint32_t>(__builtin_popcount(data[i]));
  return total;
}

uint64_t hwy_u64_popcount_sum(const uint64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::PopulationCount(hwy::HWY_NAMESPACE::LoadU(d, data + i)));
  }
  for (; i < len; ++i) total += static_cast<uint32_t>(__builtin_popcountll(data[i]));
  return total;
}

uint64_t hwy_u64_masked_popcount_sum(const uint64_t* data, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto selected = hwy::HWY_NAMESPACE::Lt(v, threshold_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, hwy::HWY_NAMESPACE::PopulationCount(v), zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += static_cast<uint32_t>(__builtin_popcountll(data[i]));
  }
  return total;
}

uint64_t hwy_u64_count_eq(const uint64_t* data, size_t len, uint64_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_ne(const uint64_t* data, size_t len, uint64_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_lt(const uint64_t* data, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_gt(const uint64_t* data, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_le(const uint64_t* data, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_ge(const uint64_t* data, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_range(const uint64_t* data, size_t len, uint64_t lo, uint64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_u64_count_closed_range(const uint64_t* data, size_t len, uint64_t lo, uint64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Ge(v, lo_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

uint64_t hwy_u64_minmax_sum(const uint64_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  uint64_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint64_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return min_value + max_value;
}

uint64_t hwy_u64_masked_minmax_sum(const uint64_t* data, size_t len, uint64_t threshold) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, UINT64_MAX);
  const auto max_sentinel = hwy::HWY_NAMESPACE::Zero(d);
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, threshold_v);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  uint64_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint64_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < threshold) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == UINT64_MAX) return 0;
  return min_value + max_value;
}

uint64_t hwy_u64_clamp_sum(const uint64_t* data, size_t len, uint64_t lo, uint64_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v));
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u64_masked_clamp_sum(const uint64_t* data, size_t len, uint64_t lo, uint64_t hi, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), clamped, zero));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u64_filter_sum(const uint64_t* data, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto selected = hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, selected);
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_u8_filter_sum(const uint8_t* data, size_t len, uint8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const hwy::HWY_NAMESPACE::Repartition<uint64_t, decltype(d)> d64;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto selected = hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), v, zero);
    total += hwy::HWY_NAMESPACE::ReduceSum(d64, hwy::HWY_NAMESPACE::SumsOf8(selected));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i];
  }
  return total;
}

uint64_t hwy_u8_clamp_sum(const uint8_t* data, size_t len, uint8_t lo, uint8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const hwy::HWY_NAMESPACE::Repartition<uint64_t, decltype(d)> d64;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    total += hwy::HWY_NAMESPACE::ReduceSum(d64, hwy::HWY_NAMESPACE::SumsOf8(clamped));
  }
  for (; i < len; ++i) {
    total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u8_masked_clamp_sum(const uint8_t* data, size_t len, uint8_t lo, uint8_t hi, uint8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const hwy::HWY_NAMESPACE::Repartition<uint64_t, decltype(d)> d64;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_v = hwy::HWY_NAMESPACE::Set(d, lo);
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto clamped = hwy::HWY_NAMESPACE::Min(hwy::HWY_NAMESPACE::Max(v, lo_v), hi_v);
    const auto selected = hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(v, threshold_v), clamped, zero);
    total += hwy::HWY_NAMESPACE::ReduceSum(d64, hwy::HWY_NAMESPACE::SumsOf8(selected));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) total += data[i] < lo ? lo : (data[i] > hi ? hi : data[i]);
  }
  return total;
}

uint64_t hwy_u8_count_lt(const uint8_t* data, size_t len, uint8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Lt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] < threshold) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_eq(const uint8_t* data, size_t len, uint8_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Eq(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] == value) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_ne(const uint8_t* data, size_t len, uint8_t value) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto value_v = hwy::HWY_NAMESPACE::Set(d, value);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ne(hwy::HWY_NAMESPACE::LoadU(d, data + i), value_v));
  }
  for (; i < len; ++i) {
    if (data[i] != value) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_gt(const uint8_t* data, size_t len, uint8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Gt(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] > threshold) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_le(const uint8_t* data, size_t len, uint8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Le(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] <= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_ge(const uint8_t* data, size_t len, uint8_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    total += hwy::HWY_NAMESPACE::CountTrue(d, hwy::HWY_NAMESPACE::Ge(hwy::HWY_NAMESPACE::LoadU(d, data + i), threshold_v));
  }
  for (; i < len; ++i) {
    if (data[i] >= threshold) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_range(const uint8_t* data, size_t len, uint8_t lo, uint8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, static_cast<uint8_t>(lo - 1));
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Lt(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] < hi) ++total;
  }
  return total;
}

uint64_t hwy_u8_count_closed_range(const uint8_t* data, size_t len, uint8_t lo, uint8_t hi) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto lo_minus_one_v = hwy::HWY_NAMESPACE::Set(d, static_cast<uint8_t>(lo - 1));
  const auto hi_v = hwy::HWY_NAMESPACE::Set(d, hi);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    total += hwy::HWY_NAMESPACE::CountTrue(
        d, hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Gt(v, lo_minus_one_v), hwy::HWY_NAMESPACE::Le(v, hi_v)));
  }
  for (; i < len; ++i) {
    if (data[i] >= lo && data[i] <= hi) ++total;
  }
  return total;
}

uint64_t hwy_u8_reverse_checksum(const uint8_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

uint64_t hwy_u32_reverse_checksum(const uint32_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

uint64_t hwy_u64_reverse_checksum(const uint64_t* data, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::Reverse(d, hwy::HWY_NAMESPACE::LoadU(d, data + i));
    total += hwy::HWY_NAMESPACE::ReduceSum(d, v);
  }
  for (; i < len; ++i) total += data[i];
  return total;
}

uint64_t hwy_u32_gather_stride_sum(const uint32_t* data, size_t rows, size_t stride) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  using DI = hwy::HWY_NAMESPACE::RebindToSigned<decltype(d)>;
  const DI di;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto indexes = hwy::HWY_NAMESPACE::Mul(
      hwy::HWY_NAMESPACE::Iota(di, 0),
      hwy::HWY_NAMESPACE::Set(di, static_cast<int32_t>(stride)));
  uint64_t total = 0;
  size_t r = 0;
  for (; r + lanes <= rows; r += lanes) {
    const auto gathered = hwy::HWY_NAMESPACE::GatherIndex(d, data + r * stride, indexes);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, gathered);
  }
  for (; r < rows; ++r) total += data[r * stride];
  return total;
}

uint64_t hwy_u64_gather_stride_sum(const uint64_t* data, size_t rows, size_t stride) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  using DI = hwy::HWY_NAMESPACE::RebindToSigned<decltype(d)>;
  const DI di;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto indexes = hwy::HWY_NAMESPACE::Mul(
      hwy::HWY_NAMESPACE::Iota(di, static_cast<int64_t>(0)),
      hwy::HWY_NAMESPACE::Set(di, static_cast<int64_t>(stride)));
  uint64_t total = 0;
  size_t r = 0;
  for (; r + lanes <= rows; r += lanes) {
    const auto gathered = hwy::HWY_NAMESPACE::GatherIndex(d, data + r * stride, indexes);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, gathered);
  }
  for (; r < rows; ++r) total += data[r * stride];
  return total;
}

void hwy_u32_scatter_stride_store(const uint32_t* data, uint32_t* out, size_t rows, size_t stride) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint32_t> d;
  using DI = hwy::HWY_NAMESPACE::RebindToSigned<decltype(d)>;
  const DI di;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto indexes = hwy::HWY_NAMESPACE::Mul(
      hwy::HWY_NAMESPACE::Iota(di, 0),
      hwy::HWY_NAMESPACE::Set(di, static_cast<int32_t>(stride)));
  size_t r = 0;
  for (; r + lanes <= rows; r += lanes) {
    const auto values = hwy::HWY_NAMESPACE::LoadU(d, data + r);
    hwy::HWY_NAMESPACE::ScatterIndex(values, d, out + r * stride, indexes);
  }
  for (; r < rows; ++r) out[r * stride] = data[r];
}

void hwy_u64_scatter_stride_store(const uint64_t* data, uint64_t* out, size_t rows, size_t stride) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  using DI = hwy::HWY_NAMESPACE::RebindToSigned<decltype(d)>;
  const DI di;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto indexes = hwy::HWY_NAMESPACE::Mul(
      hwy::HWY_NAMESPACE::Iota(di, static_cast<int64_t>(0)),
      hwy::HWY_NAMESPACE::Set(di, static_cast<int64_t>(stride)));
  size_t r = 0;
  for (; r + lanes <= rows; r += lanes) {
    const auto values = hwy::HWY_NAMESPACE::LoadU(d, data + r);
    hwy::HWY_NAMESPACE::ScatterIndex(values, d, out + r * stride, indexes);
  }
  for (; r < rows; ++r) out[r * stride] = data[r];
}

uint64_t hwy_u64_bitmix_sum(const uint64_t* a, const uint64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint64_t>(0x0000ffffffffffffull));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::LoadU(d, a + i), hwy::HWY_NAMESPACE::LoadU(d, b + i)), mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) total += (a[i] ^ b[i]) & 0x0000ffffffffffffull;
  return total;
}

uint64_t hwy_u64_masked_bitmix_sum(const uint64_t* a, const uint64_t* b, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint64_t>(0x0000ffffffffffffULL));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Xor(av, bv), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += (a[i] ^ b[i]) & 0x0000ffffffffffffULL;
  }
  return total;
}

uint64_t hwy_u64_shiftmix_sum(const uint64_t* a, const uint64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint64_t>(0x0000ffffffffffffULL));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x0000ffffffffffffULL;
  return total;
}

uint64_t hwy_u64_rotmix_sum(const uint64_t* a, const uint64_t* b, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint64_t>(0x0000ffffffffffffULL));
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, mixed);
  }
  for (; i < len; ++i) {
    const uint64_t ar = (a[i] << 5) | (a[i] >> 59);
    const uint64_t br = (b[i] >> 7) | (b[i] << 57);
    total += (ar ^ br) & 0x0000ffffffffffffULL;
  }
  return total;
}

uint64_t hwy_u64_masked_rotmix_sum(const uint64_t* a, const uint64_t* b, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint64_t>(0x0000ffffffffffffULL));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::RotateLeft<5>(av), hwy::HWY_NAMESPACE::RotateRight<7>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) {
      const uint64_t ar = (a[i] << 5) | (a[i] >> 59);
      const uint64_t br = (b[i] >> 7) | (b[i] << 57);
      total += (ar ^ br) & 0x0000ffffffffffffULL;
    }
  }
  return total;
}

uint64_t hwy_u64_masked_shiftmix_sum(const uint64_t* a, const uint64_t* b, size_t len, uint64_t threshold) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint64_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto bit_mask = hwy::HWY_NAMESPACE::Set(d, static_cast<uint64_t>(0x0000ffffffffffffULL));
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto zero = hwy::HWY_NAMESPACE::Zero(d);
  uint64_t total = 0;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto selected = hwy::HWY_NAMESPACE::And(hwy::HWY_NAMESPACE::Lt(av, threshold_v), hwy::HWY_NAMESPACE::Lt(bv, threshold_v));
    const auto mixed = hwy::HWY_NAMESPACE::And(
        hwy::HWY_NAMESPACE::Xor(hwy::HWY_NAMESPACE::ShiftLeft<3>(av), hwy::HWY_NAMESPACE::ShiftRight<5>(bv)), bit_mask);
    total += hwy::HWY_NAMESPACE::ReduceSum(d, hwy::HWY_NAMESPACE::IfThenElse(selected, mixed, zero));
  }
  for (; i < len; ++i) {
    if (a[i] < threshold && b[i] < threshold) total += ((a[i] << 3) ^ (b[i] >> 5)) & 0x0000ffffffffffffULL;
  }
  return total;
}

uint64_t hwy_u8_minmax_sum(const uint8_t* data, size_t len) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  auto min_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  auto max_v = hwy::HWY_NAMESPACE::Set(d, data[0]);
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, v);
    max_v = hwy::HWY_NAMESPACE::Max(max_v, v);
  }
  uint8_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint8_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    min_value = data[i] < min_value ? data[i] : min_value;
    max_value = data[i] > max_value ? data[i] : max_value;
  }
  return static_cast<uint64_t>(min_value) + static_cast<uint64_t>(max_value);
}

uint64_t hwy_u8_masked_minmax_sum(const uint8_t* data, size_t len, uint8_t threshold) {
  if (len == 0) return 0;

  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto threshold_v = hwy::HWY_NAMESPACE::Set(d, threshold);
  const auto min_sentinel = hwy::HWY_NAMESPACE::Set(d, static_cast<uint8_t>(UINT8_MAX));
  const auto max_sentinel = hwy::HWY_NAMESPACE::Zero(d);
  auto min_v = min_sentinel;
  auto max_v = max_sentinel;
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto v = hwy::HWY_NAMESPACE::LoadU(d, data + i);
    const auto mask = hwy::HWY_NAMESPACE::Lt(v, threshold_v);
    min_v = hwy::HWY_NAMESPACE::Min(min_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, min_sentinel));
    max_v = hwy::HWY_NAMESPACE::Max(max_v, hwy::HWY_NAMESPACE::IfThenElse(mask, v, max_sentinel));
  }
  uint8_t min_value = hwy::HWY_NAMESPACE::ReduceMin(d, min_v);
  uint8_t max_value = hwy::HWY_NAMESPACE::ReduceMax(d, max_v);
  for (; i < len; ++i) {
    if (data[i] < threshold) {
      min_value = data[i] < min_value ? data[i] : min_value;
      max_value = data[i] > max_value ? data[i] : max_value;
    }
  }
  if (min_value == UINT8_MAX) return 0;
  return static_cast<uint64_t>(min_value) + static_cast<uint64_t>(max_value);
}

void hwy_u8_satadd_blend_store(const uint8_t* a, const uint8_t* b, uint8_t* out, size_t len) {
  const hwy::HWY_NAMESPACE::ScalableTag<uint8_t> d;
  const size_t lanes = hwy::HWY_NAMESPACE::Lanes(d);
  const auto cutoff = hwy::HWY_NAMESPACE::Set(d, static_cast<uint8_t>(128));
  const auto fallback = hwy::HWY_NAMESPACE::Set(d, static_cast<uint8_t>(17));
  size_t i = 0;
  for (; i + lanes <= len; i += lanes) {
    const auto av = hwy::HWY_NAMESPACE::LoadU(d, a + i);
    const auto bv = hwy::HWY_NAMESPACE::LoadU(d, b + i);
    const auto sum = hwy::HWY_NAMESPACE::SaturatedAdd(av, bv);
    hwy::HWY_NAMESPACE::StoreU(hwy::HWY_NAMESPACE::IfThenElse(hwy::HWY_NAMESPACE::Lt(sum, cutoff), sum, fallback), d, out + i);
  }
  for (; i < len; ++i) {
    const uint16_t wide = static_cast<uint16_t>(a[i]) + static_cast<uint16_t>(b[i]);
    const uint8_t sum = static_cast<uint8_t>(wide > 255 ? 255 : wide);
    out[i] = sum < 128 ? sum : 17;
  }
}

}
