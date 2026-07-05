#pragma once

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <type_traits>

#define HWY_ATTR inline
#define HWY_INLINE inline
#define HWY_BEFORE_NAMESPACE()
#define HWY_AFTER_NAMESPACE()
#define HWY_NAMESPACE zev_compat
#define HWY_FULL(T) hwy::HWY_NAMESPACE::ScalableTag<T>

namespace hwy {
namespace HWY_NAMESPACE {

template <typename T, std::size_t N>
struct Vec {
  using Lane = T;
  static constexpr std::size_t lanes = N;
  std::array<T, N> raw{};
};

template <typename T, std::size_t N>
struct Mask {
  using Lane = T;
  static constexpr std::size_t lanes = N;
  std::array<bool, N> raw{};
};

template <typename T, std::size_t N>
struct FixedTag {
  using Lane = T;
  static constexpr std::size_t lanes = N;
};

template <typename T>
struct ScalableTag {
  using Lane = T;
  static constexpr std::size_t lanes = 16 / sizeof(T);
};

template <typename D>
using RebindToSigned = FixedTag<std::make_signed_t<typename D::Lane>, D::lanes>;

template <typename D>
using RebindToUnsigned = FixedTag<std::make_unsigned_t<typename D::Lane>, D::lanes>;

template <typename T, typename D>
using Repartition = FixedTag<T, (D::lanes * sizeof(typename D::Lane)) / sizeof(T)>;

template <typename T, std::size_t N>
HWY_ATTR constexpr std::size_t Lanes(FixedTag<T, N>) {
  return N;
}

template <typename T>
HWY_ATTR constexpr std::size_t Lanes(ScalableTag<T> d) {
  return d.lanes;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Zero(FixedTag<T, N>) {
  return {};
}

template <typename T>
HWY_ATTR Vec<T, ScalableTag<T>::lanes> Zero(ScalableTag<T>) {
  return {};
}

template <typename D, typename T = typename D::Lane>
HWY_ATTR auto Set(D d, T value) {
  Vec<T, D::lanes> out;
  out.raw.fill(value);
  return out;
}

template <typename D, typename T = typename D::Lane>
HWY_ATTR auto Iota(D d, T first) {
  Vec<T, D::lanes> out;
  for (std::size_t i = 0; i < D::lanes; ++i) out.raw[i] = static_cast<T>(first + static_cast<T>(i));
  return out;
}

template <typename D, typename T = typename D::Lane>
HWY_ATTR auto Load(D d, const T* ptr) {
  Vec<T, D::lanes> out;
  std::memcpy(out.raw.data(), ptr, sizeof(T) * D::lanes);
  return out;
}

template <typename D, typename T = typename D::Lane>
HWY_ATTR auto LoadU(D d, const T* ptr) {
  return Load(d, ptr);
}

template <typename D, typename T, std::size_t N>
HWY_ATTR auto BitCast(D, const Vec<T, N>& v) {
  using ToT = typename D::Lane;
  static_assert(sizeof(ToT) * D::lanes == sizeof(T) * N, "compat BitCast requires equal total byte size");
  Vec<ToT, D::lanes> out;
  std::memcpy(out.raw.data(), v.raw.data(), sizeof(ToT) * D::lanes);
  return out;
}

template <typename D, typename T = typename D::Lane>
HWY_ATTR void Store(const Vec<T, D::lanes>& v, D, T* ptr) {
  std::memcpy(ptr, v.raw.data(), sizeof(T) * D::lanes);
}

template <typename D, typename T = typename D::Lane>
HWY_ATTR void StoreU(const Vec<T, D::lanes>& v, D d, T* ptr) {
  Store(v, d, ptr);
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Add(const Vec<T, N>& a, const Vec<T, N>& b) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] + b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Sub(const Vec<T, N>& a, const Vec<T, N>& b) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] - b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Mul(const Vec<T, N>& a, const Vec<T, N>& b) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] * b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> And(const Vec<T, N>& a, const Vec<T, N>& b) {
  static_assert(std::is_integral_v<T>, "compat And only supports integer lanes");
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = static_cast<T>(a.raw[i] & b.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> And(const Mask<T, N>& a, const Mask<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] && b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Xor(const Vec<T, N>& a, const Vec<T, N>& b) {
  static_assert(std::is_integral_v<T>, "compat Xor only supports integer lanes");
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = static_cast<T>(a.raw[i] ^ b.raw[i]);
  return out;
}

template <int kBits, typename T, std::size_t N>
HWY_ATTR Vec<T, N> ShiftLeft(const Vec<T, N>& v) {
  static_assert(std::is_integral_v<T>, "compat ShiftLeft only supports integer lanes");
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = static_cast<T>(v.raw[i] << kBits);
  return out;
}

template <int kBits, typename T, std::size_t N>
HWY_ATTR Vec<T, N> ShiftRight(const Vec<T, N>& v) {
  static_assert(std::is_integral_v<T>, "compat ShiftRight only supports integer lanes");
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = static_cast<T>(v.raw[i] >> kBits);
  return out;
}

template <int kBits, typename T, std::size_t N>
HWY_ATTR Vec<T, N> RotateLeft(const Vec<T, N>& v) {
  static_assert(std::is_unsigned_v<T>, "compat RotateLeft only supports unsigned integer lanes");
  constexpr int kWidth = static_cast<int>(sizeof(T) * 8);
  constexpr int kShift = kBits % kWidth;
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) {
    if constexpr (kShift == 0) {
      out.raw[i] = v.raw[i];
    } else {
      out.raw[i] = static_cast<T>((v.raw[i] << kShift) | (v.raw[i] >> (kWidth - kShift)));
    }
  }
  return out;
}

template <int kBits, typename T, std::size_t N>
HWY_ATTR Vec<T, N> RotateRight(const Vec<T, N>& v) {
  static_assert(std::is_unsigned_v<T>, "compat RotateRight only supports unsigned integer lanes");
  constexpr int kWidth = static_cast<int>(sizeof(T) * 8);
  constexpr int kShift = kBits % kWidth;
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) {
    if constexpr (kShift == 0) {
      out.raw[i] = v.raw[i];
    } else {
      out.raw[i] = static_cast<T>((v.raw[i] >> kShift) | (v.raw[i] << (kWidth - kShift)));
    }
  }
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> PopulationCount(const Vec<T, N>& v) {
  static_assert(std::is_integral_v<T>, "compat PopulationCount only supports integer lanes");
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) {
    if constexpr (sizeof(T) <= sizeof(unsigned int)) {
      out.raw[i] = static_cast<T>(__builtin_popcount(static_cast<unsigned int>(v.raw[i])));
    } else if constexpr (sizeof(T) <= sizeof(unsigned long)) {
      out.raw[i] = static_cast<T>(__builtin_popcountl(static_cast<unsigned long>(v.raw[i])));
    } else {
      out.raw[i] = static_cast<T>(__builtin_popcountll(static_cast<unsigned long long>(v.raw[i])));
    }
  }
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> MulAdd(const Vec<T, N>& mul, const Vec<T, N>& x, const Vec<T, N>& add) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = mul.raw[i] * x.raw[i] + add.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Sqrt(const Vec<T, N>& v) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = __builtin_sqrt(v.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Abs(const Vec<T, N>& v) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) {
    if constexpr (std::is_floating_point_v<T>) {
      out.raw[i] = v.raw[i] < static_cast<T>(0) ? -v.raw[i] : v.raw[i];
    } else if constexpr (std::is_signed_v<T>) {
      out.raw[i] = v.raw[i] < static_cast<T>(0) ? static_cast<T>(-v.raw[i]) : v.raw[i];
    } else {
      out.raw[i] = v.raw[i];
    }
  }
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> SaturatedAdd(const Vec<T, N>& a, const Vec<T, N>& b) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) {
    if constexpr (std::is_unsigned_v<T>) {
      const T max = std::numeric_limits<T>::max();
      out.raw[i] = a.raw[i] > static_cast<T>(max - b.raw[i]) ? max : static_cast<T>(a.raw[i] + b.raw[i]);
    } else {
      const long long sum = static_cast<long long>(a.raw[i]) + static_cast<long long>(b.raw[i]);
      const long long lo = static_cast<long long>(std::numeric_limits<T>::min());
      const long long hi = static_cast<long long>(std::numeric_limits<T>::max());
      out.raw[i] = static_cast<T>(std::max(lo, std::min(hi, sum)));
    }
  }
  return out;
}

template <std::size_t N>
HWY_ATTR Vec<uint64_t, N / 8> SumsOf8(const Vec<uint8_t, N>& v) {
  static_assert(N % 8 == 0, "compat SumsOf8 expects a multiple of eight lanes");
  Vec<uint64_t, N / 8> out;
  for (std::size_t block = 0; block < N / 8; ++block) {
    uint64_t sum = 0;
    for (std::size_t lane = 0; lane < 8; ++lane) {
      sum += static_cast<uint64_t>(v.raw[block * 8 + lane]);
    }
    out.raw[block] = sum;
  }
  return out;
}

template <std::size_t N>
HWY_ATTR Vec<int64_t, N / 8> SumsOf8(const Vec<int8_t, N>& v) {
  static_assert(N % 8 == 0, "compat SumsOf8 expects a multiple of eight lanes");
  Vec<int64_t, N / 8> out;
  for (std::size_t block = 0; block < N / 8; ++block) {
    int64_t sum = 0;
    for (std::size_t lane = 0; lane < 8; ++lane) {
      sum += static_cast<int64_t>(v.raw[block * 8 + lane]);
    }
    out.raw[block] = sum;
  }
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR T ReduceSum(FixedTag<T, N>, const Vec<T, N>& v) {
  T out{};
  for (std::size_t i = 0; i < N; ++i) out += v.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR T ReduceSum(ScalableTag<T>, const Vec<T, N>& v) {
  T out{};
  for (std::size_t i = 0; i < N; ++i) out += v.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR T ReduceMin(FixedTag<T, N>, const Vec<T, N>& v) {
  T out = v.raw[0];
  for (std::size_t i = 1; i < N; ++i) out = std::min(out, v.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR T ReduceMin(ScalableTag<T>, const Vec<T, N>& v) {
  T out = v.raw[0];
  for (std::size_t i = 1; i < N; ++i) out = std::min(out, v.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR T ReduceMax(FixedTag<T, N>, const Vec<T, N>& v) {
  T out = v.raw[0];
  for (std::size_t i = 1; i < N; ++i) out = std::max(out, v.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR T ReduceMax(ScalableTag<T>, const Vec<T, N>& v) {
  T out = v.raw[0];
  for (std::size_t i = 1; i < N; ++i) out = std::max(out, v.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Min(const Vec<T, N>& a, const Vec<T, N>& b) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = std::min(a.raw[i], b.raw[i]);
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Max(const Vec<T, N>& a, const Vec<T, N>& b) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = std::max(a.raw[i], b.raw[i]);
  return out;
}

template <typename D, typename T = typename D::Lane, typename IndexVec>
HWY_ATTR auto GatherIndex(D d, const T* base, const IndexVec& indexes) {
  Vec<T, D::lanes> out;
  for (std::size_t i = 0; i < D::lanes; ++i) out.raw[i] = base[indexes.raw[i]];
  return out;
}

template <typename T, std::size_t N, typename D, typename IndexVec>
HWY_ATTR void ScatterIndex(const Vec<T, N>& v, D, T* base, const IndexVec& indexes) {
  for (std::size_t i = 0; i < N; ++i) base[indexes.raw[i]] = v.raw[i];
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> Lt(const Vec<T, N>& a, const Vec<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] < b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> Gt(const Vec<T, N>& a, const Vec<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] > b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> Le(const Vec<T, N>& a, const Vec<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] <= b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> Ge(const Vec<T, N>& a, const Vec<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] >= b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> Eq(const Vec<T, N>& a, const Vec<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] == b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Mask<T, N> Ne(const Vec<T, N>& a, const Vec<T, N>& b) {
  Mask<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = a.raw[i] != b.raw[i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> IfThenElse(const Mask<T, N>& mask, const Vec<T, N>& yes, const Vec<T, N>& no) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = mask.raw[i] ? yes.raw[i] : no.raw[i];
  return out;
}

template <typename T, std::size_t N, typename D>
HWY_ATTR std::size_t CountTrue(D, const Mask<T, N>& mask) {
  std::size_t count = 0;
  for (std::size_t i = 0; i < N; ++i) count += mask.raw[i] ? 1 : 0;
  return count;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Reverse(FixedTag<T, N>, const Vec<T, N>& v) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = v.raw[N - 1 - i];
  return out;
}

template <typename T, std::size_t N>
HWY_ATTR Vec<T, N> Reverse(ScalableTag<T>, const Vec<T, N>& v) {
  Vec<T, N> out;
  for (std::size_t i = 0; i < N; ++i) out.raw[i] = v.raw[N - 1 - i];
  return out;
}

}  // namespace HWY_NAMESPACE
}  // namespace hwy
