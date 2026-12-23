#include <cstddef>
#include <cstdint>

#include "hwy/highway.h"

static_assert(HWY_TARGET == HWY_AVX2, "This benchmark requires static AVX2 Highway");
static_assert(HWY_STATIC_TARGET == HWY_AVX2, "Unexpected Highway static target");

namespace hn = hwy::HWY_NAMESPACE;
static_assert(hn::MaxLanes(hn::ScalableTag<uint64_t>{}) == 4,
              "The scalar tail below requires four AVX2 uint64_t lanes");

namespace {
// The vector cleanup always leaves 0..3 elements. Spell out the scalar tail
// to prevent an optimizer-generated second vector loop/reduction.
inline uint64_t scalar_tail(uint64_t sum, const uint64_t* data, size_t i, size_t n) {
    switch (n - i) {
        case 3: sum += data[i + 2]; [[fallthrough]];
        case 2: sum += data[i + 1]; [[fallthrough]];
        case 1: sum += data[i]; [[fallthrough]];
        default: return sum;
    }
}
}  // namespace

// Separate independent vector accumulators; exactly one horizontal reduction
// per call. LoadU supports pointers aligned only to a uint64_t element.
extern "C" uint64_t hwy_sum1(const uint64_t* data, size_t n) {
    const hn::ScalableTag<uint64_t> d;
    const size_t lanes = hn::Lanes(d);
    auto acc0 = hn::Zero(d);
    size_t i = 0;
    for (; n - i >= lanes; i += lanes) {
        acc0 = hn::Add(acc0, hn::LoadU(d, data + i));
    }
    uint64_t sum = hn::ReduceSum(d, acc0);
    return scalar_tail(sum, data, i, n);
}

extern "C" uint64_t hwy_sum2(const uint64_t* data, size_t n) {
    const hn::ScalableTag<uint64_t> d;
    const size_t lanes = hn::Lanes(d);
    auto acc0 = hn::Zero(d);
    auto acc1 = hn::Zero(d);
    size_t i = 0;
    for (; n - i >= 2 * lanes; i += 2 * lanes) {
        acc0 = hn::Add(acc0, hn::LoadU(d, data + i));
        acc1 = hn::Add(acc1, hn::LoadU(d, data + i + lanes));
    }
    for (; n - i >= lanes; i += lanes) {
        acc0 = hn::Add(acc0, hn::LoadU(d, data + i));
    }
    uint64_t sum = hn::ReduceSum(d, hn::Add(acc0, acc1));
    return scalar_tail(sum, data, i, n);
}

extern "C" uint64_t hwy_sum4(const uint64_t* data, size_t n) {
    const hn::ScalableTag<uint64_t> d;
    const size_t lanes = hn::Lanes(d);
    auto acc0 = hn::Zero(d);
    auto acc1 = hn::Zero(d);
    auto acc2 = hn::Zero(d);
    auto acc3 = hn::Zero(d);
    size_t i = 0;
    for (; n - i >= 4 * lanes; i += 4 * lanes) {
        acc0 = hn::Add(acc0, hn::LoadU(d, data + i));
        acc1 = hn::Add(acc1, hn::LoadU(d, data + i + lanes));
        acc2 = hn::Add(acc2, hn::LoadU(d, data + i + 2 * lanes));
        acc3 = hn::Add(acc3, hn::LoadU(d, data + i + 3 * lanes));
    }
    for (; n - i >= lanes; i += lanes) {
        acc0 = hn::Add(acc0, hn::LoadU(d, data + i));
    }
    const auto combined = hn::Add(hn::Add(acc0, acc1), hn::Add(acc2, acc3));
    uint64_t sum = hn::ReduceSum(d, combined);
    return scalar_tail(sum, data, i, n);
}
