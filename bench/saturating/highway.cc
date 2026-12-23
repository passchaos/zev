#include "api.h"

#include <algorithm>
#include <limits>
#include <type_traits>

#include "hwy/highway.h"

static_assert(HWY_TARGET == HWY_AVX2, "requires real static AVX2 Highway");
static_assert(HWY_STATIC_TARGET == HWY_AVX2, "unexpected static target");
namespace hn = hwy::HWY_NAMESPACE;
static_assert(hn::MaxLanes(hn::ScalableTag<uint8_t>{}) == 32);
static_assert(hn::MaxLanes(hn::ScalableTag<uint16_t>{}) == 16);

namespace {
template <class T>
T finish(uint64_t sum, const T* data, size_t i, size_t n) {
    // The vector cleanup leaves fewer than 32 u8 / 16 u16 elements.
    // Always consume the whole tail: no data-dependent saturation exit.
    for (; i < n; ++i) sum += data[i];
    return static_cast<T>(std::min(sum, uint64_t{std::numeric_limits<T>::max()}));
}

template <class T, int Streams>
T saturated(const T* data, size_t n) {
    static_assert(Streams == 1 || Streams == 2 || Streams == 4);
    const hn::ScalableTag<T> d;
    const size_t lanes = hn::Lanes(d);
    auto a0 = hn::Zero(d);
    auto a1 = hn::Zero(d);
    auto a2 = hn::Zero(d);
    auto a3 = hn::Zero(d);
    size_t i = 0;
    for (; n - i >= Streams * lanes; i += Streams * lanes) {
        a0 = hn::SaturatedAdd(a0, hn::LoadU(d, data + i));
        if constexpr (Streams >= 2)
            a1 = hn::SaturatedAdd(a1, hn::LoadU(d, data + i + lanes));
        if constexpr (Streams == 4) {
            a2 = hn::SaturatedAdd(a2, hn::LoadU(d, data + i + 2 * lanes));
            a3 = hn::SaturatedAdd(a3, hn::LoadU(d, data + i + 3 * lanes));
        }
    }
    for (; n - i >= lanes; i += lanes)
        a0 = hn::SaturatedAdd(a0, hn::LoadU(d, data + i));
    if constexpr (Streams == 2) a0 = hn::SaturatedAdd(a0, a1);
    if constexpr (Streams == 4) {
        // Balanced combine, not a serial four-accumulator chain.
        a0 = hn::SaturatedAdd(hn::SaturatedAdd(a0, a1),
                              hn::SaturatedAdd(a2, a3));
    }
    uint64_t sum;
    if constexpr (std::is_same_v<T, uint8_t>) {
        const hn::Repartition<uint64_t, decltype(d)> d64;
        sum = hn::ReduceSum(d64, hn::SumsOf8(a0));
    } else {
        const hn::Repartition<uint32_t, decltype(d)> d32;
        // SumsOf2 produces eight u32 lanes. The entire horizontal sum is
        // <= 16 * 65535 = 1,048,560, safely below UINT32_MAX.
        sum = hn::ReduceSum(d32, hn::SumsOf2(a0));
    }
    return finish(sum, data, i, n);
}

template <class T, class V>
auto widen_block(V v) {
    if constexpr (std::is_same_v<T, uint8_t>) return hn::SumsOf8(v);
    else return hn::SumsOf4(v);
}

template <class T, int Streams>
T wide(const T* data, size_t n) {
    static_assert(Streams == 1 || Streams == 4);
    const hn::ScalableTag<T> d;
    const hn::Repartition<uint64_t, decltype(d)> d64;
    const size_t lanes = hn::Lanes(d);
    auto a0 = hn::Zero(d64);
    auto a1 = hn::Zero(d64);
    auto a2 = hn::Zero(d64);
    auto a3 = hn::Zero(d64);
    size_t i = 0;
    // BENCH-ONLY PRECONDITION: n <= 65537. Every input is unsigned and
    // <= 65535, so the total <= 65537 * 65535 = 4,294,967,295 < 2^64.
    // Every partial/vector-lane/combine/horizontal/tail sum is bounded by
    // that total. Thus uint64_t additions cannot overflow HERE. This is
    // NOT an arbitrary-length public saturating-sum algorithm.
    for (; n - i >= Streams * lanes; i += Streams * lanes) {
        a0 = hn::Add(a0, widen_block<T>(hn::LoadU(d, data + i)));
        if constexpr (Streams == 4) {
            a1 = hn::Add(a1, widen_block<T>(hn::LoadU(d, data + i + lanes)));
            a2 = hn::Add(a2, widen_block<T>(hn::LoadU(d, data + i + 2 * lanes)));
            a3 = hn::Add(a3, widen_block<T>(hn::LoadU(d, data + i + 3 * lanes)));
        }
    }
    for (; n - i >= lanes; i += lanes)
        a0 = hn::Add(a0, widen_block<T>(hn::LoadU(d, data + i)));
    if constexpr (Streams == 4)
        a0 = hn::Add(hn::Add(a0, a1), hn::Add(a2, a3));
    return finish(hn::ReduceSum(d64, a0), data, i, n);
}
}  // namespace

#define DEFINE_HIGHWAY(T, suffix) \
    extern "C" T sat_hwy1_##suffix(const T* p, size_t n) { return saturated<T, 1>(p, n); } \
    extern "C" T sat_hwy2_##suffix(const T* p, size_t n) { return saturated<T, 2>(p, n); } \
    extern "C" T sat_hwy4_##suffix(const T* p, size_t n) { return saturated<T, 4>(p, n); } \
    extern "C" T wide_hwy1_##suffix(const T* p, size_t n) { return wide<T, 1>(p, n); } \
    extern "C" T wide_hwy4_##suffix(const T* p, size_t n) { return wide<T, 4>(p, n); }
DEFINE_HIGHWAY(uint8_t, u8)
DEFINE_HIGHWAY(uint16_t, u16)
#undef DEFINE_HIGHWAY
