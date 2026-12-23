#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cinttypes>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <vector>

extern "C" {
uint64_t zev_old(const uint64_t*, size_t);
uint64_t zev_new(const uint64_t*, size_t);
uint64_t hwy_sum1(const uint64_t*, size_t);
uint64_t hwy_sum2(const uint64_t*, size_t);
uint64_t hwy_sum4(const uint64_t*, size_t);
}

namespace {
using SumFn = uint64_t (*)(const uint64_t*, size_t);
using Clock = std::chrono::steady_clock;
constexpr size_t kMaxLength = 65537;
constexpr size_t kSamples = 6;
constexpr std::array<SumFn, kSamples> kFunctions = {
    zev_old, zev_old, zev_new, hwy_sum1, hwy_sum2, hwy_sum4};
constexpr std::array<const char*, kSamples> kNames = {
    "old", "old_aa", "new", "hwy1", "hwy2", "hwy4"};
using Input = std::array<uint64_t, kMaxLength + 8>;

uint64_t next_random(uint64_t& state) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
}

// Volatile element reads prevent vectorization of this independent unsigned
// scalar oracle. This function is never called within a timed interval.
[[gnu::noinline]] uint64_t oracle(const uint64_t* data, size_t n) {
    const volatile uint64_t* scalar = data;
    uint64_t sum = 0;
    for (size_t i = 0; i < n; ++i) {
        sum += scalar[i];
    }
    return sum;
}

void check(size_t which, const uint64_t* data, size_t n, uint64_t expected,
           const char* pattern, size_t offset) {
    SumFn fn = kFunctions[which];
    asm volatile("" : "+r"(fn) : : "memory");
    const uint64_t actual = fn(data, n);
    if (actual != expected) {
        std::fprintf(stderr,
                     "mismatch: impl=%s pattern=%s n=%zu offset=%zu "
                     "expected=0x%016" PRIx64 " actual=0x%016" PRIx64 "\n",
                     kNames[which], pattern, n, offset, expected, actual);
        std::exit(EXIT_FAILURE);
    }
}

// Every A/A/B/Highway sample uses exactly this same noinline timing loop.
// The opaque function pointer and no-LTO build keep calls indirect; the result
// escape prevents dead-code elimination. No checking, allocation, or CSV I/O
// occurs between the clock reads.
[[gnu::noinline]] double measure(SumFn fn, const uint64_t* data, size_t n,
                                size_t iterations) {
    asm volatile("" : "+r"(fn) : : "memory");
    const auto start = Clock::now();
    for (size_t i = 0; i < iterations; ++i) {
        const uint64_t result = fn(data, n);
        asm volatile("" : : "m"(result) : "memory");
    }
    const auto end = Clock::now();
    return std::chrono::duration<double, std::nano>(end - start).count() /
           static_cast<double>(iterations);
}

std::vector<size_t> correctness_lengths() {
    std::vector<size_t> lengths;
    for (size_t n = 0; n <= 129; ++n) {
        lengths.push_back(n);
    }
    for (size_t power = 1; power <= 65536; power *= 2) {
        lengths.push_back(power - 1);
        lengths.push_back(power);
        lengths.push_back(power + 1);
    }
    std::sort(lengths.begin(), lengths.end());
    lengths.erase(std::unique(lengths.begin(), lengths.end()), lengths.end());
    return lengths;
}

void correctness(Input& storage) {
    constexpr std::array<const char*, 5> patterns = {
        "zero", "max", "alternating_max_one", "highest_bit", "full_width_random"};
    const auto lengths = correctness_lengths();
    for (size_t pattern = 0; pattern < patterns.size(); ++pattern) {
        uint64_t seed = UINT64_C(0xc381b715ab314915);
        for (size_t i = 0; i < storage.size(); ++i) {
            switch (pattern) {
                case 0: storage[i] = 0; break;
                case 1: storage[i] = UINT64_MAX; break;
                case 2: storage[i] = (i % 2 == 0) ? UINT64_MAX : 1; break;
                case 3: storage[i] = UINT64_C(1) << 63; break;
                default: storage[i] = next_random(seed); break;
            }
        }
        for (size_t offset = 0; offset < 8; ++offset) {
            const uint64_t* data = storage.data() + offset;
            for (size_t n : lengths) {
                const uint64_t expected = oracle(data, n);
                for (size_t which = 0; which < kSamples; ++which) {
                    check(which, data, n, expected, patterns[pattern], offset);
                }
            }
        }
    }
    std::fprintf(stderr, "correctness passed: 5 patterns, %zu lengths, "
                         "8 offsets, 6 sample slots\n", lengths.size());
}

std::vector<size_t> benchmark_lengths() {
    std::vector<size_t> lengths;
    for (size_t n = 0; n <= 33; ++n) {
        lengths.push_back(n);
    }
    for (size_t n : {63, 64, 65, 127, 128, 129, 255, 256, 257,
                     1023, 1024, 1025, 8191, 8192, 8193,
                     65535, 65536, 65537}) {
        lengths.push_back(n);
    }
    return lengths;
}

void benchmark(Input& storage, size_t rounds, FILE* csv) {
    uint64_t seed = UINT64_C(0x7a539df106ec2b85);
    for (auto& value : storage) {
        value = next_random(seed);
    }
    // storage is 64-byte aligned by main, so offset 1 is only element aligned:
    // the timed address is 8 mod 64 (also 8 mod 32 and 8 mod 16).
    const uint64_t* data = storage.data() + 1;
    std::fprintf(csv, "length,offset,round,iterations,order,old_ns,old_aa_ns,"
                      "new_ns,hwy1_ns,hwy2_ns,hwy4_ns\n");
    for (size_t n : benchmark_lengths()) {
        const uint64_t expected = oracle(data, n);
        const size_t iterations = std::max<size_t>(16, 131072 / (n + 1));
        for (size_t round = 0; round < rounds; ++round) {
            std::array<double, kSamples> times{};
            std::array<char, kSamples + 1> order{};
            // Adjacent rounds pair each rotation with its exact reverse.
            // Every 12 rounds each slot occupies every position twice.
            const size_t rotation = (round / 2) % kSamples;
            const bool reverse = (round % 2) != 0;
            for (size_t position = 0; position < kSamples; ++position) {
                const size_t step = reverse ? kSamples - 1 - position : position;
                const size_t which = (rotation + step) % kSamples;
                order[position] = static_cast<char>('0' + which);
                // Also validates each implementation immediately before every
                // timed sample, including both calls to the old A/A target.
                check(which, data, n, expected, "timed_full_width_random", 1);
                times[which] = measure(kFunctions[which], data, n, iterations);
            }
            std::fprintf(csv, "%zu,1,%zu,%zu,%s,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
                         n, round, iterations, order.data(), times[0], times[1],
                         times[2], times[3], times[4], times[5]);
        }
    }
}
}  // namespace

int main(int argc, char** argv) {
    if (argc > 3) {
        std::fprintf(stderr, "usage: %s [rounds=12] [csv=wrapping.csv]\n", argv[0]);
        return EXIT_FAILURE;
    }
    size_t rounds = 12;
    if (argc >= 2) {
        char* end = nullptr;
        errno = 0;
        const unsigned long long parsed = std::strtoull(argv[1], &end, 10);
        if (errno != 0 || end == argv[1] || *end != '\0' || argv[1][0] == '-' ||
            parsed == 0 || parsed > std::numeric_limits<size_t>::max()) {
            std::fprintf(stderr, "rounds must be a positive size_t integer\n");
            return EXIT_FAILURE;
        }
        rounds = static_cast<size_t>(parsed);
    }
    if (rounds % 12 != 0) {
        std::fprintf(stderr, "note: complete order balance requires a multiple "
                             "of 12 rounds\n");
    }
    alignas(64) Input storage{};
    correctness(storage);
    const char* csv_path = argc >= 3 ? argv[2] : "wrapping.csv";
    FILE* csv = std::fopen(csv_path, "w");
    if (csv == nullptr) {
        std::perror(csv_path);
        return EXIT_FAILURE;
    }
    benchmark(storage, rounds, csv);
    const bool write_error = std::ferror(csv) != 0;
    const int close_status = std::fclose(csv);
    if (write_error || close_status != 0) {
        std::fprintf(stderr, "failed to write CSV: %s\n", csv_path);
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
