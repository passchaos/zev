#include <cstddef>
#include <cstdint>
#include <cstring>
#include "hwy/highway.h"

#if defined(__x86_64__)
static_assert(HWY_TARGET == HWY_AVX2, "Build the x86 comparison for Highway AVX2");
#endif

template <size_t MaxLanes, bool Scratch = false>
static size_t Filter(const uint8_t* input, size_t length, uint8_t* output,
                     size_t capacity, size_t* consumed) {
  namespace hn = hwy::HWY_NAMESPACE;
  const hn::CappedTag<uint8_t, MaxLanes> d;
  const size_t lanes = hn::Lanes(d);
  size_t i = 0;
  size_t written = 0;
  for (; length - i >= lanes; i += lanes) {
    auto value = hn::LoadU(d, input + i);
    auto space = hn::Or(hn::Eq(value, hn::Set(d, 32)),
                        hn::Le(hn::Sub(value, hn::Set(d, 9)), hn::Set(d, 4)));
    auto keep = hn::Not(space);
    if (hn::AllTrue(d, keep) && capacity - written >= lanes) {
      hn::StoreU(value, d, output + written);
      written += lanes;
      continue;
    }
    if (hn::AllFalse(d, keep)) continue;
    const size_t count = hn::CountTrue(d, keep);
    if (count > capacity - written) break;
    if constexpr (Scratch) {
      alignas(32) uint8_t temporary[MaxLanes];
      const size_t copied = hn::CompressStore(value, keep, d, temporary);
      std::memcpy(output + written, temporary, copied);
      written += copied;
    } else {
#if defined(__x86_64__)
      // Highway's x86 AVX2 byte implementation writes an exact prefix.
      written += hn::CompressBlendedStore(value, keep, d, output + written);
#else
      if (capacity - written >= lanes) {
        written += hn::CompressBlendedStore(value, keep, d, output + written);
      } else {
        uint8_t temporary[MaxLanes] = {};
        hn::CompressBlendedStore(value, keep, d, temporary);
        std::memcpy(output + written, temporary, count);
        written += count;
      }
#endif
    }
  }
  for (; i < length; ++i) {
    const uint8_t byte = input[i];
    if (byte == 32 || (byte >= 9 && byte <= 13)) continue;
    if (written == capacity) break;
    output[written++] = byte;
  }
  *consumed = i;
  return written;
}

extern "C" size_t zev_filter_highway(const uint8_t* input, size_t length,
                                    uint8_t* output, size_t capacity,
                                    size_t* consumed) {
  return Filter<16>(input, length, output, capacity, consumed);
}

#if defined(__x86_64__)
extern "C" size_t zev_filter_highway32(const uint8_t* input, size_t length,
                                      uint8_t* output, size_t capacity,
                                      size_t* consumed) {
  return Filter<32>(input, length, output, capacity, consumed);
}

extern "C" size_t zev_filter_highway32_scratch(const uint8_t* input, size_t length,
                                              uint8_t* output, size_t capacity,
                                              size_t* consumed) {
  return Filter<32, true>(input, length, output, capacity, consumed);
}
#endif
