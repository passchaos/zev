#include <cstddef>
#include <cstdint>
#include "hwy/highway.h"

extern "C" __attribute__((noinline)) size_t zev_layout_highway(
    const uint8_t* src, size_t len, uint8_t* dst, size_t capacity) {
  namespace hn = hwy::HWY_NAMESPACE;
  using D = hn::CappedTag<uint8_t, 16>;
  const D d;
  const size_t lanes = hn::Lanes(d);
  const size_t frames = (len < capacity ? len : capacity) / 4;
  size_t i = 0;
  for (; frames - i >= lanes; i += lanes) {
    hn::Vec<D> r, g, b, a;
    hn::LoadInterleaved4(d, src + i * 4, r, g, b, a);
    hn::StoreInterleaved4(b, g, r, a, d, dst + i * 4);
  }
  for (; i < frames; ++i) {
    const uint8_t r = src[i * 4], g = src[i * 4 + 1];
    const uint8_t b = src[i * 4 + 2], a = src[i * 4 + 3];
    dst[i * 4] = b; dst[i * 4 + 1] = g;
    dst[i * 4 + 2] = r; dst[i * 4 + 3] = a;
  }
  return frames * 4;
}
