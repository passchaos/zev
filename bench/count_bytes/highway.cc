#include <algorithm>
#include <cstddef>
#include <cstdint>

#include "hwy/highway.h"

static_assert(HWY_TARGET == HWY_AVX2, "Build this comparison for Highway AVX2");
namespace hn = hwy::HWY_NAMESPACE;

template <class D>
HWY_INLINE auto Continuation(D d, const uint8_t* bytes) {
  const hn::RebindToSigned<D> di;
  return hn::RebindMask(d, hn::Lt(hn::BitCast(di, hn::LoadU(d, bytes)), hn::Set(di, -64)));
}

template <size_t N>
HWY_INLINE size_t CountTailBlock(const uint8_t* bytes, size_t len, size_t& offset) {
  const hn::FixedTag<uint8_t, N> d;
  if (len - offset < N) return 0;
  const size_t count = hn::CountTrue(d, Continuation(d, bytes + offset));
  offset += N;
  return count;
}

HWY_INLINE size_t CountMasked(const uint8_t* bytes, size_t len, size_t offset) {
  const hn::ScalableTag<uint8_t> d;
  const size_t lanes = hn::Lanes(d);
  size_t count = 0;
  for (; len - offset >= lanes; offset += lanes) {
    count += hn::CountTrue(d, Continuation(d, bytes + offset));
  }
  count += CountTailBlock<16>(bytes, len, offset);
  count += CountTailBlock<8>(bytes, len, offset);
  count += CountTailBlock<4>(bytes, len, offset);
  switch (len - offset) {
    case 3: count += (bytes[offset + 2] & 0xc0) == 0x80; [[fallthrough]];
    case 2: count += (bytes[offset + 1] & 0xc0) == 0x80; [[fallthrough]];
    case 1: count += (bytes[offset] & 0xc0) == 0x80; [[fallthrough]];
    case 0: return count;
  }
  return count;
}

extern "C" __attribute__((noinline, aligned(64))) size_t count_bytes_highway_popcnt(
    const uint8_t* bytes, size_t len) {
  return len - CountMasked(bytes, len, 0);
}

extern "C" __attribute__((noinline, aligned(64))) size_t count_bytes_highway_sums8(
    const uint8_t* bytes, size_t len) {
  const hn::ScalableTag<uint8_t> d;
  const hn::Repartition<uint64_t, decltype(d)> dw;
  const size_t lanes = hn::Lanes(d);
  const size_t group_bytes = 4 * lanes;
  if (len < group_bytes) return len - CountMasked(bytes, len, 0);

  auto totals = hn::Zero(dw);
  size_t offset = 0;
  size_t prefix_count = 0;
  if (len >= 4 * group_bytes) {
    offset = -reinterpret_cast<uintptr_t>(bytes) & (lanes - 1);
    if (offset != 0) {
      const uint32_t prefix_mask = (uint32_t{1} << offset) - 1;
      prefix_count = hwy::PopCount(static_cast<uint32_t>(hn::BitsFromMask(d, Continuation(d, bytes))) & prefix_mask);
    }
  }
  while (len - offset >= group_bytes) {
    // Each byte lane sums at most 4 * 63 matches before widening.
    const size_t groups = std::min((len - offset) / group_bytes, size_t{63});
    const size_t end = offset + groups * group_bytes;
    auto a = hn::Zero(d);
    auto b = hn::Zero(d);
    auto c = hn::Zero(d);
    auto e = hn::Zero(d);
    for (; offset < end; offset += group_bytes) {
      a = hn::Sub(a, hn::VecFromMask(d, Continuation(d, bytes + offset)));
      b = hn::Sub(b, hn::VecFromMask(d, Continuation(d, bytes + offset + lanes)));
      c = hn::Sub(c, hn::VecFromMask(d, Continuation(d, bytes + offset + 2 * lanes)));
      e = hn::Sub(e, hn::VecFromMask(d, Continuation(d, bytes + offset + 3 * lanes)));
    }
    totals = hn::Add(totals, hn::SumsOf8(hn::Add(hn::Add(a, b), hn::Add(c, e))));
  }
  return len - prefix_count - hn::ReduceSum(dw, totals) - CountMasked(bytes, len, offset);
}
