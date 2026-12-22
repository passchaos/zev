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
  const auto keep_bytes = [d](auto value) {
    auto space = hn::Or(hn::Eq(value, hn::Set(d, 32)),
                        hn::Le(hn::Sub(value, hn::Set(d, 9)), hn::Set(d, 4)));
    return hn::Not(space);
  };
  size_t i = 0;
  size_t written = 0;
#if defined(__x86_64__)
  if constexpr (MaxLanes == 32 && Scratch) {
    constexpr size_t kBatch = 4 * MaxLanes;
    const bool scan_dropped = length >= kBatch &&
        (capacity == 0 || (capacity >= kBatch &&
                           hn::AllFalse(d, keep_bytes(hn::LoadU(d, input)))));
    if (!scan_dropped && length >= kBatch && capacity >= kBatch) {
      const size_t limit = length < capacity ? length : capacity;
      for (; limit - i >= kBatch; i += kBatch) {
        const auto v0 = hn::LoadU(d, input + i);
        const auto v1 = hn::LoadU(d, input + i + MaxLanes);
        const auto v2 = hn::LoadU(d, input + i + 2 * MaxLanes);
        const auto v3 = hn::LoadU(d, input + i + 3 * MaxLanes);
        const auto keep = hn::And(hn::And(keep_bytes(v0), keep_bytes(v1)),
                                  hn::And(keep_bytes(v2), keep_bytes(v3)));
        if (!hn::AllTrue(d, keep)) break;
        hn::StoreU(v0, d, output + i);
        hn::StoreU(v1, d, output + i + MaxLanes);
        hn::StoreU(v2, d, output + i + 2 * MaxLanes);
        hn::StoreU(v3, d, output + i + 3 * MaxLanes);
      }
      written = i;
    } else if (scan_dropped) {
      for (; length - i >= kBatch; i += kBatch) {
        const auto k0 = keep_bytes(hn::LoadU(d, input + i));
        const auto k1 = keep_bytes(hn::LoadU(d, input + i + MaxLanes));
        const auto k2 = keep_bytes(hn::LoadU(d, input + i + 2 * MaxLanes));
        const auto k3 = keep_bytes(hn::LoadU(d, input + i + 3 * MaxLanes));
        if (hn::AllFalse(d, hn::Or(hn::Or(k0, k1), hn::Or(k2, k3)))) continue;

        const decltype(k0) masks[] = {k0, k1, k2, k3};
        for (size_t block = 0; block < 4; ++block) {
          const intptr_t lane = hn::FindFirstTrue(d, masks[block]);
          if (lane < 0) continue;
          i += block * MaxLanes + static_cast<size_t>(lane);
          break;
        }
        if (capacity == 0) {
          *consumed = i;
          return 0;
        }
        break;
      }
    }
  }
#endif
  for (; length - i >= lanes; i += lanes) {
    auto value = hn::LoadU(d, input + i);
    auto keep = keep_bytes(value);
    if (hn::AllTrue(d, keep)) {
      const size_t remaining = capacity - written;
      if (remaining < lanes) {
        if (remaining != 0) std::memcpy(output + written, input + i, remaining);
        *consumed = i + remaining;
        return capacity;
      }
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
