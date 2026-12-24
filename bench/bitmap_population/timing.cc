#include "bench.h"

#include <ctime>

namespace bitmap_bench {
namespace {

std::uint64_t clock_ns() {
    timespec time{};
    if (clock_gettime(CLOCK_MONOTONIC_RAW, &time) != 0) fail("clock_gettime failed");
    return std::uint64_t(time.tv_sec) * 1000000000ULL + std::uint64_t(time.tv_nsec);
}

}  // namespace

__attribute__((noinline)) std::size_t invoke(Kernel kernel, Input& input) {
    // The compiler cannot resolve this register to a particular implementation.
    asm volatile("" : "+r"(kernel) : : "memory");
    return kernel(input.bitmap, input.bitmap_len, input.bit_offset, input.n,
                  input.src.data(), input.dst(), input.n);
}

__attribute__((noinline)) Sample measure(Kernel kernel, Input& input,
                                        std::size_t iterations) {
    asm volatile("" : "+r"(kernel) : : "memory");
    const auto expected = input.expected.size();
    const auto start = clock_ns();
    std::uint64_t result_checksum = 0;
    for (std::size_t i = 0; i < iterations; ++i) {
        // One shared indirect boundary, including all validation overhead.
        const auto result = kernel(input.bitmap, input.bitmap_len, input.bit_offset,
                                   input.n, input.src.data(), input.dst(), input.n);
        if (result != expected) fail("timed return mismatch at iteration " + std::to_string(i));
        result_checksum += result;
    }
    const auto end = clock_ns();
    if (result_checksum != std::uint64_t(expected) * iterations)
        fail("timed return checksum mismatch");
    return {end - start, result_checksum};
}

}  // namespace bitmap_bench
