// Streaming CRC-32/CRC-32C using real Highway polynomial multiplication.
// The fold is adapted from Highway's CRC-64 example and Vort's reflected fold.
#include <cstddef>
#include <cstdint>
#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "crc/highway.cc"
#include "hwy/foreach_target.h"
#include "hwy/highway.h"
#ifndef ZEV_HWY_NAMESPACE
#define ZEV_HWY_NAMESPACE zev_highway_crc
#endif

HWY_BEFORE_NAMESPACE();
namespace ZEV_HWY_NAMESPACE {
namespace HWY_NAMESPACE {
namespace hn = hwy::HWY_NAMESPACE;

template <uint32_t Poly> constexpr uint64_t Ref(unsigned steps) {
  uint32_t value = 1;
  for (unsigned i = 0; i < steps; ++i)
    value = (value >> 1) ^ (Poly & (uint32_t{0} - (value & 1)));
  return uint64_t(value) << 1;
}
template <uint32_t Poly>
static uint32_t Bitwise(uint32_t state, const uint8_t* bytes, size_t len) {
  for (size_t i = 0; i < len; ++i) {
    state ^= bytes[i];
    for (unsigned bit = 0; bit < 8; ++bit)
      state = (state >> 1) ^ (Poly & (uint32_t{0} - (state & 1)));
  }
  return state;
}
template <uint32_t Poly>
static uint32_t Crc(uint32_t previous, const uint8_t* bytes, size_t len) {
  uint32_t state = ~previous;
#if HWY_TARGET != HWY_SCALAR
  if (len >= 16) {
    const hn::Full128<uint64_t> d64;
    const hn::Full128<uint8_t> d8;
    const auto keys = hn::Dup128VecFromValues(d64, Ref<Poly>(129), Ref<Poly>(65));
    auto total = hn::BitCast(d64, hn::LoadU(d8, bytes));
#if HWY_IS_BIG_ENDIAN
    total = hn::ReverseLaneBytes(total);
#endif
    total = hn::Xor(total, hn::Dup128VecFromValues(d64, state, 0));
    size_t offset = 16;
    for (; len - offset >= 16; offset += 16) {
      auto block = hn::BitCast(d64, hn::LoadU(d8, bytes + offset));
#if HWY_IS_BIG_ENDIAN
      block = hn::ReverseLaneBytes(block);
#endif
      total = hn::Xor3(hn::CLMulLower(total, keys), hn::CLMulUpper(total, keys), block);
    }
#if HWY_IS_BIG_ENDIAN
    total = hn::ReverseLaneBytes(total);
#endif
    uint8_t folded[16];
    hn::StoreU(hn::BitCast(d8, total), d8, folded);
    state = Bitwise<Poly>(0, folded, 16);
    return ~Bitwise<Poly>(state, bytes + offset, len - offset);
  }
#endif
  return ~Bitwise<Poly>(state, bytes, len);
}
uint32_t Compute(uint32_t previous, const uint8_t* bytes, size_t len, uint32_t kind) {
  return kind == 0 ? Crc<0xedb88320>(previous, bytes, len)
                   : Crc<0x82f63b78>(previous, bytes, len);
}
int64_t Target() { return HWY_TARGET; }
}  // namespace HWY_NAMESPACE
}  // namespace ZEV_HWY_NAMESPACE
HWY_AFTER_NAMESPACE();

#if HWY_ONCE
namespace ZEV_HWY_NAMESPACE {
#if defined(ZEV_HWY_NATIVE_STATIC)
extern "C" uint32_t zev_hwy_crc_native(uint32_t prev, const uint8_t* bytes, size_t len, uint32_t kind) {
  return HWY_STATIC_DISPATCH(Compute)(prev, bytes, len, kind);
}
#else
HWY_EXPORT(Compute);
HWY_EXPORT(Target);
extern "C" uint32_t zev_hwy_crc_static(uint32_t prev, const uint8_t* bytes, size_t len, uint32_t kind) {
  return HWY_STATIC_DISPATCH(Compute)(prev, bytes, len, kind);
}
extern "C" uint32_t zev_hwy_crc_dynamic(uint32_t prev, const uint8_t* bytes, size_t len, uint32_t kind) {
  return HWY_DYNAMIC_DISPATCH(Compute)(prev, bytes, len, kind);
}
extern "C" const char* zev_hwy_crc_target() {
  return hwy::TargetName(HWY_DYNAMIC_DISPATCH(Target)());
}
#endif
}  // namespace ZEV_HWY_NAMESPACE
#endif
