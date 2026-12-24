#include "bench.h"

#include <algorithm>
#include <cstdlib>
#include <iostream>

namespace bitmap_bench {
namespace {

std::uint64_t random_word(std::uint64_t& state) {
    state += 0x9e3779b97f4a7c15ULL;
    auto z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

std::uint64_t checksum(const volatile std::uint32_t* data, std::size_t size) {
    std::uint64_t hash = 14695981039346656037ULL;
    for (std::size_t i = 0; i < size; ++i) {
        hash ^= data[i];
        hash *= 1099511628211ULL;
    }
    return hash;
}

}  // namespace

[[noreturn]] void fail(const std::string& message) {
    std::cerr << "bitmap_population: " << message << '\n';
    std::exit(1);
}

void FreeBytes::operator()(std::uint8_t* ptr) const { std::free(ptr); }

Input::Input(std::size_t count, const char* kind, std::size_t offset)
    : n(count), bit_offset(offset), bitmap_len((offset + count + 7) / 8),
      pattern(kind), bitmap(nullptr), src(count),
      output(count + 2 * guard_words, sentinel) {
    void* storage = nullptr;
    if (posix_memalign(&storage, 64, bitmap_len + 65) != 0) fail("allocation failed");
    allocation.reset(static_cast<std::uint8_t*>(storage));
    std::fill_n(allocation.get(), bitmap_len + 65, std::uint8_t{0xd3});
    bitmap = allocation.get() + 1;  // EXACTLY 1 mod 64, including tiny cases.
    std::uint64_t seed = 0x6f31a9057d82b4c3ULL ^ n ^ (offset << 48);
    for (std::size_t i = 0; i < bitmap_len; ++i)
        bitmap[i] = static_cast<std::uint8_t>(random_word(seed));
    if (pattern == "null" || pattern == "full" || pattern == "zero_prefix") {
        const auto limit = pattern == "zero_prefix" ? 3 * n / 4 : n;
        // Modify logical bits only. Unused head/tail bits retain random data.
        for (std::size_t i = 0; i < limit; ++i) {
            const auto bit = bit_offset + i;
            const auto mask = static_cast<std::uint8_t>(1u << (bit % 8));
            if (pattern == "full") bitmap[bit / 8] |= mask;
            else bitmap[bit / 8] &= static_cast<std::uint8_t>(~mask);
        }
    } else if (pattern == "zero_first_word") {
        // Interior excludes the separately counted first/last bytes. For tiny
        // windows, clear only the existing interior (possibly no bytes).
        const auto interior = bitmap_len > 2 ? bitmap_len - 2 : 0;
        std::fill_n(bitmap + 1, std::min<std::size_t>(8, interior), std::uint8_t{0});
    } else if (pattern != "random") {
        fail("unknown input pattern");
    }
    for (auto& value : src) value = static_cast<std::uint32_t>(random_word(seed));
    original_bitmap.assign(allocation.get(), allocation.get() + bitmap_len + 65);
    original_src = src;

    // Independent volatile, scalar, one-bit-at-a-time oracle: neither a
    // compiler popcount nor either Zig implementation defines expectations.
    const volatile std::uint8_t* bits = bitmap;
    const volatile std::uint32_t* values = src.data();
    for (std::size_t i = 0; i < n; ++i) {
        const auto bit = bit_offset + i;
        if ((bits[bit / 8] >> (bit % 8)) & 1u) {
            const std::uint32_t value = values[i];
            expected.push_back(value);
        }
    }
}

void Input::reset_output() { std::fill(output.begin(), output.end(), sentinel); }

std::uint64_t Input::verify(bool compression) const {
    const auto written = compression ? expected.size() : 0;
    const volatile std::uint32_t* actual = output.data();
    for (std::size_t i = 0; i < output.size(); ++i) {
        const auto want = i >= guard_words && i - guard_words < written
                              ? expected[i - guard_words]
                              : sentinel;
        if (actual[i] != want)
            fail("output/content/sentinel mismatch at word " + std::to_string(i) +
                 " n=" + std::to_string(n) + " pattern=" + pattern +
                 " offset=" + std::to_string(bit_offset));
    }
    if (!std::equal(original_bitmap.begin(), original_bitmap.end(), allocation.get()))
        fail("bitmap or bitmap guard modified");
    if (src != original_src) fail("source modified");
    if (!compression) return 0;
    const auto actual_hash = checksum(actual + guard_words, written);
    if (actual_hash != checksum(expected.data(), expected.size()))
        fail("output checksum mismatch");
    return actual_hash;
}

}  // namespace bitmap_bench
