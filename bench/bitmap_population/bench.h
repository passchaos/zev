#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace bitmap_bench {

using Kernel = std::size_t (*)(const std::uint8_t*, std::size_t, std::size_t,
                              std::size_t, const std::uint32_t*, std::uint32_t*,
                              std::size_t);
inline constexpr std::array<std::size_t, 13> lengths = {
    1, 63, 511, 1023, 1031, 1032, 1033, 2056, 2057, 2073, 4096, 32768, 1048579};
inline constexpr std::array<const char*, 5> patterns = {
    "null", "full", "random", "zero_prefix", "zero_first_word"};
inline constexpr std::array<std::array<unsigned, 3>, 6> orders = {{
    {{0, 1, 2}}, {{1, 2, 0}}, {{2, 0, 1}},
    {{2, 1, 0}}, {{1, 0, 2}}, {{0, 2, 1}},
}};
inline constexpr std::size_t guard_words = 16;
inline constexpr std::uint32_t sentinel = 0xa5c39e71;

[[noreturn]] void fail(const std::string& message);

struct FreeBytes {
    void operator()(std::uint8_t* ptr) const;
};

struct Input {
    std::size_t n;
    std::size_t bit_offset;
    std::size_t bitmap_len;
    std::string pattern;
    std::unique_ptr<std::uint8_t, FreeBytes> allocation;
    std::uint8_t* bitmap;
    std::vector<std::uint8_t> original_bitmap;
    std::vector<std::uint32_t> src;
    std::vector<std::uint32_t> original_src;
    std::vector<std::uint32_t> expected;
    std::vector<std::uint32_t> output;

    Input(std::size_t count, const char* kind, std::size_t offset);
    std::uint32_t* dst() { return output.data() + guard_words; }
    void reset_output();
    std::uint64_t verify(bool compression) const;
};

struct Sample {
    std::uint64_t elapsed_ns;
    std::uint64_t return_checksum;
};

// Defined in a separate translation unit; all old/aa/new and API slots share it.
Sample measure(Kernel kernel, Input& input, std::size_t iterations);
std::size_t invoke(Kernel kernel, Input& input);

}  // namespace bitmap_bench

extern "C" {
#define BITMAP_DECL(name)                                                      \
    std::size_t name(const std::uint8_t*, std::size_t, std::size_t, std::size_t, \
                     const std::uint32_t*, std::uint32_t*, std::size_t)
BITMAP_DECL(old_population);
BITMAP_DECL(new_population);
BITMAP_DECL(old_compress_u32);
BITMAP_DECL(new_compress_u32);
#undef BITMAP_DECL
}
