#include "api.h"

#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <type_traits>
#include <vector>

namespace {
constexpr size_t kMaxLength = 65537;
constexpr size_t kSlots = 8;
constexpr std::array<size_t, 18> kLongLengths = {
    63, 64, 65, 127, 128, 129, 255, 256, 257, 1023, 1024, 1025,
    8191, 8192, 8193, 65535, 65536, 65537};
constexpr std::array<const char*, kSlots> kNames = {
    "old", "aa", "new", "sat1", "sat2", "sat4", "wide1", "wide4"};
template <class T> using Fn = T (*)(const T*, size_t);
template <class T> using Input = std::array<T, kMaxLength + 8>;
template <class T> const char* type_name() {
    return std::is_same_v<T, uint8_t> ? "u8" : "u16";
}
template <class T> std::array<Fn<T>, kSlots> functions();
template <> std::array<Fn<uint8_t>, kSlots> functions<uint8_t>() {
    return {old_u8, old_u8, new_u8, sat_hwy1_u8, sat_hwy2_u8,
            sat_hwy4_u8, wide_hwy1_u8, wide_hwy4_u8};
}
template <> std::array<Fn<uint16_t>, kSlots> functions<uint16_t>() {
    return {old_u16, old_u16, new_u16, sat_hwy1_u16, sat_hwy2_u16,
            sat_hwy4_u16, wide_hwy1_u16, wide_hwy4_u16};
}
uint64_t next_random(uint64_t& state) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
}

// Independent scalar, volatile-read oracle; no saturation until AFTER the
// entire sum. For n <= 65537 even u16's total <= 4,294,967,295 < 2^64.
template <class T>
[[gnu::noinline]] T oracle(const T* data, size_t n) {
    const volatile T* scalar = data;
    uint64_t sum = 0;
    for (size_t i = 0; i < n; ++i) sum += scalar[i];
    return static_cast<T>(std::min(sum, uint64_t{std::numeric_limits<T>::max()}));
}

struct Audit {
    size_t count = 0;
    uint64_t actual = 0;
    uint64_t expected = 0;
    void add(uint64_t a, uint64_t e) {
        // Intentional unsigned wrapping checksum, order-sensitive.
        actual = actual * UINT64_C(0x9e3779b185ebca87) + a + count;
        expected = expected * UINT64_C(0x9e3779b185ebca87) + e + count;
        ++count;
    }
    void report(const char* label, const char* type) const {
        if (actual != expected) {
            std::fprintf(stderr, "checksum mismatch: %s %s\n", label, type);
            std::exit(EXIT_FAILURE);
        }
        std::fprintf(stderr, "%s type=%s check_count=%zu checksum=%016" PRIx64
                     " expected_checksum=%016" PRIx64 " verified=yes\n",
                     label, type, count, actual, expected);
    }
};
template <class T>
void check(Fn<T> fn, size_t which, const T* data, size_t n, T expected,
           const char* pattern, size_t offset, Audit& audit) {
    asm volatile("" : "+r"(fn) : : "memory");
    const T actual = fn(data, n);
    if (actual != expected) {
        std::fprintf(stderr, "mismatch type=%s impl=%s pattern=%s length=%zu "
                     "offset=%zu expected=%u actual=%u\n", type_name<T>(),
                     kNames[which], pattern, n, offset,
                     unsigned(expected), unsigned(actual));
        std::exit(EXIT_FAILURE);
    }
    audit.add(actual, expected);
}

struct Measurement { double ns; uint64_t checksum; };
// Exactly one noinline loop per type for all eight slots. The opaque function
// pointer, no-LTO build, and result escape keep indirect calls and their results.
// No checking, allocation or CSV I/O lies between clock reads. A common checksum
// accumulation is included for EVERY slot, and is checked outside the timer.
template <class T>
[[gnu::noinline]] Measurement measure(Fn<T> fn, const T* data, size_t n,
                                    size_t iterations) {
    asm volatile("" : "+r"(fn) : : "memory");
    uint64_t checksum = 0;
    const auto start = std::chrono::steady_clock::now();
    for (size_t i = 0; i < iterations; ++i) {
        const T result = fn(data, n);
        asm volatile("" : : "m"(result) : "memory");
        checksum += result;
    }
    const auto end = std::chrono::steady_clock::now();
    return {std::chrono::duration<double, std::nano>(end - start).count() /
                static_cast<double>(iterations), checksum};
}

std::vector<size_t> lengths(size_t last_short) {
    std::vector<size_t> result;
    for (size_t n = 0; n <= last_short; ++n) result.push_back(n);
    result.insert(result.end(), kLongLengths.begin(), kLongLengths.end());
    std::sort(result.begin(), result.end());
    result.erase(std::unique(result.begin(), result.end()), result.end());
    return result;
}

template <class T>
void correctness(Input<T>& storage, Audit& total) {
    constexpr std::array<const char*, 5> patterns = {
        "zero", "max", "max1", "highbit", "fullrandom"};
    const auto fns = functions<T>();
    const auto sizes = lengths(129);
    Audit audit;
    for (size_t pattern = 0; pattern < patterns.size(); ++pattern) {
        uint64_t seed = UINT64_C(0xc381b715ab314915);
        for (size_t i = 0; i < storage.size(); ++i) {
            switch (pattern) {
                case 0: storage[i] = 0; break;
                case 1: storage[i] = std::numeric_limits<T>::max(); break;
                case 2: storage[i] = i % 2 == 0 ? std::numeric_limits<T>::max() : 1; break;
                case 3: storage[i] = T{1} << (sizeof(T) * 8 - 1); break;
                default: storage[i] = static_cast<T>(next_random(seed)); break;
            }
        }
        for (size_t offset = 0; offset < 8; ++offset) {
            const T* data = storage.data() + offset;
            for (size_t n : sizes) {
                const T expected = oracle(data, n);
                for (size_t which = 0; which < kSlots; ++which)
                    check(fns[which], which, data, n, expected,
                          patterns[pattern], offset, audit);
            }
        }
    }
    audit.report("full_correctness", type_name<T>());
    std::fprintf(stderr, "coverage type=%s patterns=5 lengths=%zu offsets=8 slots=8\n",
                 type_name<T>(), sizes.size());
    total.add(audit.actual, audit.expected);
    // Aggregate exact invocation count separately; total's own checksum records
    // the two independently verified per-type checksums.
}

template <class T>
void benchmark(Input<T>& storage, size_t rounds, FILE* csv) {
    constexpr std::array<const char*, 3> patterns = {"zero", "sparse1", "fullrandom"};
    const auto fns = functions<T>();
    const auto sizes = lengths(33);
    Audit audit;
    for (size_t pattern = 0; pattern < patterns.size(); ++pattern) {
        uint64_t seed = UINT64_C(0x7a539df106ec2b85);
        for (size_t i = 0; i < storage.size(); ++i) {
            if (pattern == 0) storage[i] = 0;
            else if (pattern == 1) storage[i] = i % 1024 == 1 ? 1 : 0;
            else storage[i] = static_cast<T>(next_random(seed));
        }
        // The alignas(64) base + 1 element is 1 mod 64 for u8, 2 mod 64 for u16.
        const T* data = storage.data() + 1;
        for (size_t n : sizes) {
            const T expected = oracle(data, n);
            const size_t iterations = std::max<size_t>(16, 131072 / (n + 1));
            for (size_t round = 0; round < rounds; ++round) {
                std::array<double, kSlots> times{};
                std::array<char, kSlots + 1> order{};
                // Adjacent rounds are exact reversals of one rotation. In each
                // complete 16-round cycle every slot occupies every position twice.
                const size_t rotation = (round / 2) % kSlots;
                const bool reverse = round % 2 != 0;
                for (size_t pos = 0; pos < kSlots; ++pos) {
                    const size_t step = reverse ? kSlots - 1 - pos : pos;
                    const size_t which = (rotation + step) % kSlots;
                    order[pos] = static_cast<char>('0' + which);
                    check(fns[which], which, data, n, expected, patterns[pattern], 1, audit);
                    const Measurement result = measure(fns[which], data, n, iterations);
                    const uint64_t expected_checksum = uint64_t{expected} * iterations;
                    if (result.checksum != expected_checksum) {
                        std::fprintf(stderr, "timed checksum mismatch type=%s impl=%s "
                                     "pattern=%s length=%zu round=%zu\n",
                                     type_name<T>(), kNames[which], patterns[pattern], n, round);
                        std::exit(EXIT_FAILURE);
                    }
                    audit.add(result.checksum, expected_checksum);
                    times[which] = result.ns;
                }
                std::fprintf(csv, "%s,%s,%zu,%zu,%zu,%s,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
                             type_name<T>(), patterns[pattern], n, round, iterations, order.data(),
                             times[0], times[1], times[2], times[3], times[4], times[5], times[6], times[7]);
            }
        }
    }
    audit.report("timed_samples_and_checksums", type_name<T>());
}
}  // namespace

int main(int argc, char** argv) {
    const bool check_only = argc == 2 && std::strcmp(argv[1], "--check-only") == 0;
    if (argc > 3) {
        std::fprintf(stderr, "usage: %s [rounds=16] [outputcsv=saturated.csv] | --check-only\n", argv[0]);
        return EXIT_FAILURE;
    }
    size_t rounds = 16;
    if (!check_only && argc >= 2) {
        char* end = nullptr;
        errno = 0;
        const auto parsed = std::strtoull(argv[1], &end, 10);
        if (errno || end == argv[1] || *end != '\0' || argv[1][0] == '-' ||
            parsed == 0 || parsed > std::numeric_limits<size_t>::max()) {
            std::fprintf(stderr, "rounds must be a positive size_t integer\n");
            return EXIT_FAILURE;
        }
        rounds = static_cast<size_t>(parsed);
    }
    if (!check_only && rounds % 16 != 0)
        std::fprintf(stderr, "note: full order balance requires a multiple of 16 rounds\n");
    alignas(64) Input<uint8_t> bytes{};
    alignas(64) Input<uint16_t> words{};
    Audit total;
    correctness(bytes, total);
    correctness(words, total);
    total.report("full_correctness_type_checksums", "u8+u16");
    std::fprintf(stderr, "full_correctness_check_count=%zu\n", 2 * 5 * lengths(129).size() * 8 * kSlots);
    // Return BEFORE opening the CSV, filling timed inputs, or calling any timer.
    if (check_only) {
        std::fprintf(stderr, "check-only passed; timer not called; no CSV created\n");
        return EXIT_SUCCESS;
    }
    const char* path = argc >= 3 ? argv[2] : "saturated.csv";
    FILE* csv = std::fopen(path, "w");
    if (!csv) { std::perror(path); return EXIT_FAILURE; }
    std::fprintf(csv, "type,pattern,length,round,iterations,order,old_ns,aa_ns,new_ns,"
                      "sat1_ns,sat2_ns,sat4_ns,wide1_ns,wide4_ns\n");
    benchmark(bytes, rounds, csv);
    benchmark(words, rounds, csv);
    const bool error = std::ferror(csv) != 0;
    const int close_status = std::fclose(csv);
    if (error || close_status != 0) {
        std::fprintf(stderr, "failed to write CSV: %s\n", path);
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
