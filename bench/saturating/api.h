#ifndef SATURATED_BENCH_API_H_
#define SATURATED_BENCH_API_H_

#include <cstddef>
#include <cstdint>

// Benchmark-only ABI: readable element-aligned [p, p+n), 0 <= n <= 65537.
// All returns are min(mathematical unsigned sum, max(T)); n == 0 returns 0.
// In particular, wide_hwy* relies on this length bound for uint64_t safety:
// n * max(T) <= 65537 * 65535 = 4,294,967,295. Not an arbitrary-length API.
extern "C" {
uint8_t old_u8(const uint8_t*, size_t);
uint8_t new_u8(const uint8_t*, size_t);
uint16_t old_u16(const uint16_t*, size_t);
uint16_t new_u16(const uint16_t*, size_t);
#define DECLARE_HIGHWAY(T, suffix) \
    T sat_hwy1_##suffix(const T*, size_t); \
    T sat_hwy2_##suffix(const T*, size_t); \
    T sat_hwy4_##suffix(const T*, size_t); \
    T wide_hwy1_##suffix(const T*, size_t); \
    T wide_hwy4_##suffix(const T*, size_t)
DECLARE_HIGHWAY(uint8_t, u8);
DECLARE_HIGHWAY(uint16_t, u16);
#undef DECLARE_HIGHWAY
}
#endif
