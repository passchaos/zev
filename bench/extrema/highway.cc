#include <algorithm>
#include <cstddef>
#include <cstdint>
#include "hwy/highway.h"

static_assert(HWY_TARGET == HWY_AVX2, "Build this comparison for Highway AVX2");
namespace hn = hwy::HWY_NAMESPACE;

template <typename T, size_t Accumulators, typename D>
static void Extrema(D d, const T* data, size_t length, T* result) {
  const size_t width = hn::Lanes(d);
  if constexpr (Accumulators > 1) {
    if (length < width * Accumulators) return Extrema<T, 1>(d, data, length, result);
  }
  T lo = data[0], hi = lo;
  size_t i = 0;
  if (length >= width) {
    hn::Vec<decltype(d)> lower[Accumulators], upper[Accumulators];
    for (size_t k = 0; k < Accumulators; ++k) lower[k] = upper[k] = hn::LoadU(d, data + k * width);
    i = width * Accumulators;
    for (; length - i >= width * Accumulators; i += width * Accumulators) {
      for (size_t k = 0; k < Accumulators; ++k) {
        const auto v = hn::LoadU(d, data + i + k * width);
        lower[k] = hn::Min(lower[k], v);
        upper[k] = hn::Max(upper[k], v);
      }
    }
    for (; length - i >= width; i += width) {
      const auto v = hn::LoadU(d, data + i);
      lower[0] = hn::Min(lower[0], v);
      upper[0] = hn::Max(upper[0], v);
    }
    if (i != length) {
      const auto v = hn::LoadU(d, data + length - width);
      lower[0] = hn::Min(lower[0], v);
      upper[0] = hn::Max(upper[0], v);
      i = length;
    }
    for (size_t k = 1; k < Accumulators; ++k) {
      lower[0] = hn::Min(lower[0], lower[k]);
      upper[0] = hn::Max(upper[0], upper[k]);
    }
    lo = hn::ReduceMin(d, lower[0]);
    hi = hn::ReduceMax(d, upper[0]);
  }
  for (; i < length; ++i) {
    lo = std::min(lo, data[i]);
    hi = std::max(hi, data[i]);
  }
  result[0] = lo;
  result[1] = hi;
}

template <typename T, size_t Accumulators>
static void CompareExtrema(const T* data, size_t length, T* result) {
  const hn::ScalableTag<T> d;
  if (length >= hn::Lanes(d)) return Extrema<T, Accumulators>(d, data, length, result);
  Extrema<T, 1>(hn::CappedTag<T, 16 / sizeof(T)>(), data, length, result);
}

extern "C" void highway_i32(const int32_t* p, size_t n, int32_t* r) { CompareExtrema<int32_t, 1>(p, n, r); }
extern "C" void highway2_i32(const int32_t* p, size_t n, int32_t* r) { CompareExtrema<int32_t, 2>(p, n, r); }
extern "C" void highway4_i32(const int32_t* p, size_t n, int32_t* r) { CompareExtrema<int32_t, 4>(p, n, r); }
extern "C" void highway_u8(const uint8_t* p, size_t n, uint8_t* r) { CompareExtrema<uint8_t, 1>(p, n, r); }
extern "C" void highway2_u8(const uint8_t* p, size_t n, uint8_t* r) { CompareExtrema<uint8_t, 2>(p, n, r); }
extern "C" void highway4_u8(const uint8_t* p, size_t n, uint8_t* r) { CompareExtrema<uint8_t, 4>(p, n, r); }
extern "C" void highway_u16(const uint16_t* p, size_t n, uint16_t* r) { CompareExtrema<uint16_t, 1>(p, n, r); }
extern "C" void highway2_u16(const uint16_t* p, size_t n, uint16_t* r) { CompareExtrema<uint16_t, 2>(p, n, r); }
extern "C" void highway4_u16(const uint16_t* p, size_t n, uint16_t* r) { CompareExtrema<uint16_t, 4>(p, n, r); }
