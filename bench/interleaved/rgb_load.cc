#include <cstddef>
#include <cstdint>

#include "hwy/highway.h"

static_assert(HWY_TARGET == HWY_AVX2, "Build this comparison for Highway AVX2");
namespace hn = hwy::HWY_NAMESPACE;

extern "C" void rgb_load_tail_u8(const uint8_t*, size_t, uint8_t*, uint8_t*, uint8_t*);
extern "C" void rgb_load_tail_u16(const uint16_t*, size_t, uint16_t*, uint16_t*, uint16_t*);

template <size_t VectorBytes, typename T>
static inline void LoadRgb(const T* __restrict src, size_t count,
                           T* __restrict red, T* __restrict green, T* __restrict blue) {
  const hn::FixedTag<T, VectorBytes / sizeof(T)> d;
  const size_t lanes = hn::Lanes(d);
  size_t i = 0;
  for (; count - i >= lanes; i += lanes) {
    hn::Vec<decltype(d)> r, g, b;
    hn::LoadInterleaved3(d, src + 3 * i, r, g, b);
    hn::StoreU(r, d, red + i);
    hn::StoreU(g, d, green + i);
    hn::StoreU(b, d, blue + i);
  }
  if (i == count) return;
  if constexpr (sizeof(T) == 1) {
    rgb_load_tail_u8(src + 3 * i, count - i, red + i, green + i, blue + i);
  } else {
    rgb_load_tail_u16(src + 3 * i, count - i, red + i, green + i, blue + i);
  }
}

extern "C" __attribute__((noinline, aligned(64))) void rgb_load_highway_u8(
    const uint8_t* src, size_t count, uint8_t* red, uint8_t* green, uint8_t* blue) {
  LoadRgb<32>(src, count, red, green, blue);
}

extern "C" __attribute__((noinline, aligned(64))) void rgb_load_highway_u8x16(
    const uint8_t* src, size_t count, uint8_t* red, uint8_t* green, uint8_t* blue) {
  LoadRgb<16>(src, count, red, green, blue);
}

extern "C" __attribute__((noinline, aligned(64))) void rgb_load_highway_u16(
    const uint16_t* src, size_t count, uint16_t* red, uint16_t* green, uint16_t* blue) {
  LoadRgb<32>(src, count, red, green, blue);
}
