#include <cstddef>
#include <cstdint>
#include "hwy/highway.h"
namespace hn = hwy::HWY_NAMESPACE;
using D = hn::CappedTag<uint16_t, 16>;
static_assert(hn::MaxLanes(D()) == 16);

extern "C" void highway_rgb16_one(const uint16_t * __restrict red, const uint16_t * __restrict green, const uint16_t * __restrict blue, uint16_t * __restrict dst) {
  const D d;
  hn::StoreInterleaved3(hn::LoadU(d, red), hn::LoadU(d, green), hn::LoadU(d, blue), d, dst);
}

extern "C" void highway_rgb16_all(const uint16_t * __restrict red, const uint16_t * __restrict green, const uint16_t * __restrict blue, uint16_t * __restrict dst, size_t blocks) {
  const D d;
  for (size_t i = 0; i < blocks; ++i) {
    hn::StoreInterleaved3(hn::LoadU(d, red + i * 16), hn::LoadU(d, green + i * 16), hn::LoadU(d, blue + i * 16), d, dst + i * 48);
  }
}
