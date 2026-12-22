#include <cstddef>
#include <cstdint>

#include "hwy/highway.h"

static_assert(HWY_TARGET == HWY_AVX2, "Build the comparison for Highway AVX2");
namespace hn = hwy::HWY_NAMESPACE;

namespace {
template <size_t kEntries>
HWY_INLINE void ExpandPlanar(const uint8_t* indices, size_t len,
                             const uint8_t* planar, uint8_t* out) {
  const hn::FixedTag<uint8_t, 32> d;
  const hn::Vec<decltype(d)> low[] = {
      hn::LoadU(d, planar), hn::LoadU(d, planar + 64), hn::LoadU(d, planar + 128)};
  const hn::Vec<decltype(d)> high[] = {
      hn::LoadU(d, planar + 32), hn::LoadU(d, planar + 96), hn::LoadU(d, planar + 160)};
  size_t i = 0;
  for (; len - i >= 32; i += 32) {
    const auto index = hn::LoadU(d, indices + i);
    const auto valid = hn::Lt(index, hn::Set(d, uint8_t{kEntries}));
    const auto lookup = hn::IndicesFromVec(d, hn::And(index, hn::Set(d, uint8_t{kEntries - 1})));
    hn::Vec<decltype(d)> rgb[3];
    for (size_t channel = 0; channel < 3; ++channel) {
      if constexpr (kEntries == 32) {
        rgb[channel] = hn::TableLookupLanes(low[channel], lookup);
      } else {
        rgb[channel] = hn::TwoTablesLookupLanes(low[channel], high[channel], lookup);
      }
      rgb[channel] = hn::IfThenElseZero(valid, rgb[channel]);
    }
    hn::StoreInterleaved3(rgb[0], rgb[1], rgb[2], d, out + 3 * i);
  }
  for (; i < len; ++i) {
    const size_t index = indices[i];
    out[3 * i] = index < kEntries ? planar[index] : 0;
    out[3 * i + 1] = index < kEntries ? planar[64 + index] : 0;
    out[3 * i + 2] = index < kEntries ? planar[128 + index] : 0;
  }
}
}  // namespace

extern "C" void zev_palette_highway(const uint8_t* indices, size_t len,
                                    const uint8_t* planar, size_t palette_len,
                                    uint8_t* out) {
  if (palette_len <= 32) {
    ExpandPlanar<32>(indices, len, planar, out);
  } else {
    ExpandPlanar<64>(indices, len, planar, out);
  }
}

extern "C" void zev_palette_highway_gather(const uint8_t* indices, size_t len,
                                           const int32_t* words, uint8_t* out) {
  const hn::FixedTag<int32_t, 8> dw;
  const hn::FixedTag<uint8_t, 32> db;
  const hn::FixedTag<uint8_t, 16> dh;
  const hn::FixedTag<uint8_t, 8> di;
  alignas(16) static constexpr uint8_t kPack[16] = {
      0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, 0x80, 0x80, 0x80, 0x80};
  const auto pack = hn::LoadDup128(db, kPack);
  size_t i = 0;
  for (; len - i >= 8; i += 8) {
    const auto index = hn::PromoteTo(dw, hn::LoadU(di, indices + i));
    const auto colors = hn::GatherIndex(dw, words, index);
    const auto packed = hn::TableLookupBytesOr0(hn::BitCast(db, colors), pack);
    const auto lo = hn::LowerHalf(dh, packed);
    const auto hi = hn::UpperHalf(dh, packed);
    hn::StoreU(hn::Or(lo, hn::ShiftLeftBytes<12>(dh, hi)), dh, out + 3 * i);
    hn::StoreU(hn::LowerHalf(di, hn::ShiftRightBytes<4>(dh, hi)), di, out + 3 * i + 16);
  }
  for (; i < len; ++i) {
    const uint32_t rgb = static_cast<uint32_t>(words[indices[i]]);
    out[3 * i] = static_cast<uint8_t>(rgb);
    out[3 * i + 1] = static_cast<uint8_t>(rgb >> 8);
    out[3 * i + 2] = static_cast<uint8_t>(rgb >> 16);
  }
}
