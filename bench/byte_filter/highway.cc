#include <cstddef>
#include <cstdint>
#include <cstring>
#include "hwy/highway.h"

// The public destination needs no padding. Highway's blended store may
// touch a whole vector, so use a local vector for the exact-capacity edge.
extern "C" size_t zev_filter_highway(const uint8_t* input, size_t length,
                                    uint8_t* output, size_t capacity,
                                    size_t* consumed) {
  namespace hn = hwy::HWY_NAMESPACE;
  const hn::CappedTag<uint8_t, 16> d;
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
    if (capacity - written >= lanes) {
      written += hn::CompressBlendedStore(value, keep, d, output + written);
    } else {
      uint8_t temporary[16] = {};
      hn::CompressBlendedStore(value, keep, d, temporary);
      std::memcpy(output + written, temporary, count);
      written += count;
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
