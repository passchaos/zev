#include <cstddef>
#include <cstdint>
#include <cstring>
#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "lexical_highway.cc"
#include "hwy/foreach_target.h"
#include "hwy/highway.h"
#ifndef ZEV_HWY_NAMESPACE
#define ZEV_HWY_NAMESPACE zev_highway
#endif

HWY_BEFORE_NAMESPACE();
namespace ZEV_HWY_NAMESPACE {
namespace HWY_NAMESPACE {
namespace hn = hwy::HWY_NAMESPACE;

static float Decode(uint16_t word) {
  const uint32_t bits = uint32_t(word) << 16;
  float value;
  std::memcpy(&value, &bits, sizeof(value));
  return value;
}
static float Round(double total, double count) {
  const float mean = static_cast<float>(total / count);
  uint32_t bits;
  std::memcpy(&bits, &mean, sizeof(bits));
  bits = (bits + 0x7fff + ((bits >> 16) & 1)) & 0xffff0000;
  float value;
  std::memcpy(&value, &bits, sizeof(value));
  return value;
}

size_t Means(const uint16_t* words, size_t words_len, const uint32_t* tokens,
             size_t token_len, size_t width, float* output, size_t output_len) {
  if (!width || !token_len || words_len % width || output_len < width) return 0;
  for (size_t i = 0; i < token_len; ++i) if (tokens[i] >= words_len / width) return 0;
  const hn::CappedTag<double, 8> d;
  const size_t lanes = hn::Lanes(d);
  const auto count = hn::Set(d, static_cast<double>(token_len));
  double scratch[8];
  size_t column = 0;
  for (; width - column >= lanes; column += lanes) {
    auto total = hn::Zero(d);
    for (size_t i = 0; i < token_len; ++i) {
      const uint16_t* row = words + size_t(tokens[i]) * width + column;
      for (size_t lane = 0; lane < lanes; ++lane) scratch[lane] = Decode(row[lane]);
      total = hn::Add(total, hn::LoadU(d, scratch));
    }
    hn::StoreU(hn::Div(total, count), d, scratch);
    for (size_t lane = 0; lane < lanes; ++lane) output[column + lane] = Round(scratch[lane], 1);
  }
  for (; column < width; ++column) {
    double total = 0;
    for (size_t i = 0; i < token_len; ++i) total += Decode(words[size_t(tokens[i]) * width + column]);
    output[column] = Round(total, static_cast<double>(token_len));
  }
  return width;
}
int64_t Target() { return HWY_TARGET; }
}  // namespace HWY_NAMESPACE
}  // namespace ZEV_HWY_NAMESPACE
HWY_AFTER_NAMESPACE();

#if HWY_ONCE
namespace ZEV_HWY_NAMESPACE {
#if defined(ZEV_HWY_NATIVE_STATIC)
extern "C" size_t zev_hwy_means_native(const uint16_t* words, size_t words_len, const uint32_t* tokens, size_t token_len, size_t width, float* out, size_t out_len) {
  return HWY_STATIC_DISPATCH(Means)(words, words_len, tokens, token_len, width, out, out_len);
}
#else
HWY_EXPORT(Means);
HWY_EXPORT(Target);
extern "C" size_t zev_hwy_means_static(const uint16_t* words, size_t words_len, const uint32_t* tokens, size_t token_len, size_t width, float* out, size_t out_len) {
  return HWY_STATIC_DISPATCH(Means)(words, words_len, tokens, token_len, width, out, out_len);
}
extern "C" size_t zev_hwy_means_dynamic(const uint16_t* words, size_t words_len, const uint32_t* tokens, size_t token_len, size_t width, float* out, size_t out_len) {
  return HWY_DYNAMIC_DISPATCH(Means)(words, words_len, tokens, token_len, width, out, out_len);
}
extern "C" const char* zev_hwy_target() {
  return hwy::TargetName(HWY_DYNAMIC_DISPATCH(Target)());
}
#endif
}  // namespace ZEV_HWY_NAMESPACE
#endif
