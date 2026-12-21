// Count UTF-8 starts, without validation; all loads remain within the slice.
#include <cstddef>
#include <cstdint>
#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "highway.cc"
#include "hwy/foreach_target.h"
#include "hwy/highway.h"

#ifndef ZEV_HWY_NAMESPACE
#define ZEV_HWY_NAMESPACE zev_highway
#endif

HWY_BEFORE_NAMESPACE();
namespace ZEV_HWY_NAMESPACE {
namespace HWY_NAMESPACE {
namespace hn = hwy::HWY_NAMESPACE;

size_t Count(const uint8_t* bytes, size_t len) {
  const hn::ScalableTag<uint8_t> d;
  const size_t lanes = hn::Lanes(d);
  const auto mask = hn::Set(d, 0xc0);
  const auto continuation = hn::Set(d, 0x80);
  size_t offset = 0, count = 0;
  for (; len - offset >= lanes; offset += lanes) {
    const auto values = hn::LoadU(d, bytes + offset);
    count += hn::CountTrue(d, hn::Ne(hn::And(values, mask), continuation));
  }
  for (; offset < len; ++offset) count += (bytes[offset] & 0xc0) != 0x80;
  return count;
}

int64_t Target() { return HWY_TARGET; }
}  // namespace HWY_NAMESPACE
}  // namespace ZEV_HWY_NAMESPACE
HWY_AFTER_NAMESPACE();

#if HWY_ONCE
namespace ZEV_HWY_NAMESPACE {
#if defined(ZEV_HWY_NATIVE_STATIC)
extern "C" size_t zev_hwy_native(const uint8_t* bytes, size_t len) {
  return HWY_STATIC_DISPATCH(Count)(bytes, len);
}
#else
HWY_EXPORT(Count);
HWY_EXPORT(Target);
extern "C" size_t zev_hwy_static(const uint8_t* bytes, size_t len) {
  return HWY_STATIC_DISPATCH(Count)(bytes, len);
}
extern "C" size_t zev_hwy_dynamic(const uint8_t* bytes, size_t len) {
  return HWY_DYNAMIC_DISPATCH(Count)(bytes, len);
}
extern "C" const char* zev_hwy_target() {
  return hwy::TargetName(HWY_DYNAMIC_DISPATCH(Target)());
}
#endif
}  // namespace ZEV_HWY_NAMESPACE
#endif
