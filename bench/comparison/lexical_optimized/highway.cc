// Stronger ordered-BF16 comparison: vector conversion, independent column groups.
// Build host-only with HWY_COMPILE_ONLY_STATIC and the same ISA as Zev.
#include <cstddef>
#include <cstdint>
#include <cstring>
#include "hwy/highway.h"
namespace hn = hwy::HWY_NAMESPACE;

static float ScalarRound(double total, double count) {
  const float mean = static_cast<float>(total / count);
  uint32_t bits;
  std::memcpy(&bits, &mean, sizeof(bits));
  bits = (bits + 0x7fff + ((bits >> 16) & 1)) & 0xffff0000;
  float value;
  std::memcpy(&value, &bits, sizeof(value));
  return value;
}

template <size_t Groups>
static size_t Means(const uint16_t* words, size_t words_len,
                    const uint32_t* tokens, size_t token_len, size_t width,
                    float* output, size_t output_len) {
  if (!width || !token_len || words_len % width || output_len < width) return 0;
  for (size_t i = 0; i < token_len; ++i)
    if (tokens[i] >= words_len / width) return 0;
  const hn::CappedTag<double, 4> d;
  const hn::Rebind<float, decltype(d)> df;
  const hn::Rebind<uint32_t, decltype(d)> du32;
  const hn::Rebind<uint16_t, decltype(d)> du16;
  const size_t lanes = hn::Lanes(d);
  const auto count = hn::Set(d, static_cast<double>(token_len));
  size_t column = 0;
  for (; width - column >= Groups * lanes; column += Groups * lanes) {
    hn::Vec<decltype(d)> total[Groups];
    for (size_t group = 0; group < Groups; ++group) total[group] = hn::Zero(d);
    for (size_t i = 0; i < token_len; ++i) {
      const uint16_t* row = words + size_t(tokens[i]) * width + column;
      for (size_t group = 0; group < Groups; ++group) {
        const auto bits = hn::ShiftLeft<16>(hn::PromoteTo(du32, hn::LoadU(du16, row + group * lanes)));
        const auto values = hn::PromoteTo(d, hn::BitCast(df, bits));
        total[group] = hn::Add(total[group], values);
      }
    }
    for (size_t group = 0; group < Groups; ++group) {
      const auto bits = hn::BitCast(du32, hn::DemoteTo(df, hn::Div(total[group], count)));
      const auto bias = hn::Add(hn::Set(du32, 0x7fff), hn::And(hn::ShiftRight<16>(bits), hn::Set(du32, 1)));
      const auto rounded = hn::And(hn::Add(bits, bias), hn::Set(du32, 0xffff0000));
      hn::StoreU(hn::BitCast(df, rounded), df, output + column + group * lanes);
    }
  }
  // Exact scalar tail, no padding or invalid-lane arithmetic.
  for (; column < width; ++column) {
    double total = 0.0;
    for (size_t i = 0; i < token_len; ++i) {
      const uint32_t bits = uint32_t(words[size_t(tokens[i]) * width + column]) << 16;
      float value;
      std::memcpy(&value, &bits, sizeof(value));
      total += static_cast<double>(value);
    }
    output[column] = ScalarRound(total, static_cast<double>(token_len));
  }
  return width;
}
#define ENTRY(G) \
extern "C" size_t zev_hwy_vector_g##G(const uint16_t* w, size_t wn, const uint32_t* t, size_t tn, size_t width, float* out, size_t on) { return Means<G>(w,wn,t,tn,width,out,on); }
ENTRY(1)
ENTRY(2)
ENTRY(4)
