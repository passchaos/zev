#include "bench.h"

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <limits>
#include <sched.h>
#include <unistd.h>

namespace bitmap_bench {
namespace {

struct Options {
    const char* layout = nullptr;
    bool check_only = false;
    std::size_t rounds = 12;
    std::size_t work = 8388608;
};

std::size_t positive_number(const char* text) {
    for (const char* digit = text; *digit; ++digit) {
        if (*digit < '0' || *digit > '9') fail("invalid positive integer");
    }
    char* end = nullptr;
    errno = 0;
    const auto value = std::strtoull(text, &end, 10);
    if (errno || !*text || *end || value == 0 ||
        value > std::numeric_limits<std::size_t>::max()) fail("invalid positive integer");
    return static_cast<std::size_t>(value);
}

Options options(int argc, char** argv) {
    Options result;
    // Use actual symbol placement, so both ELF layouts share the exact same
    // C++ objects and do not rely on a filename or a build-time label.
    result.layout = reinterpret_cast<std::uintptr_t>(old_population) <
                            reinterpret_cast<std::uintptr_t>(new_population)
                        ? "old_new" : "new_old";
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--check-only") result.check_only = true;
        else if (arg == "--rounds" && i + 1 < argc) result.rounds = positive_number(argv[++i]);
        else if (arg == "--work" && i + 1 < argc) result.work = positive_number(argv[++i]);
        else if (arg == "--help") {
            std::cout << "Usage: bitmap-{old_new,new_old} [--check-only] [--rounds 12] [--work 8388608]\n"
                      << "Timing requires taskset affinity to exactly one CPU. CSV goes to stdout.\n"
                      << "Rounds must be a multiple of 6. Work controls fixed per-case iterations:\n"
                      << "clamp(work / bitmap_bytes,8,2000000) for population, or / n for compression.\n";
            std::exit(0);
        } else fail("unknown/incomplete argument: " + arg);
    }
    if (result.rounds % orders.size() != 0) fail("rounds must be a positive multiple of 6");
    return result;
}

std::uintptr_t address(Kernel kernel) { return reinterpret_cast<std::uintptr_t>(kernel); }

void emit(const Options& opt, const char* api, const Input& input,
          std::size_t round, unsigned position, unsigned slot, Kernel kernel,
          std::size_t iterations, Sample sample, std::uint64_t content_checksum) {
    static constexpr const char* names[] = {"old", "aa", "new"};
    std::cout << "1," << (opt.check_only ? "check" : "timing") << ',' << opt.layout << ','
              << getpid() << ',' << sched_getcpu() << ',' << api << ',' << input.n << ','
              << input.pattern << ',' << input.bit_offset << ",1," << round << ',' << position
              << ',' << names[slot] << ',' << iterations << ',' << sample.elapsed_ns << ','
              << std::setprecision(17) << double(sample.elapsed_ns) / double(iterations) << ','
              << input.expected.size() << ',' << sample.return_checksum << ',' << content_checksum
              << ",0x" << std::hex << address(kernel)
              << ",0x" << reinterpret_cast<std::uintptr_t>(&measure)
              << ",0x" << reinterpret_cast<std::uintptr_t>(input.bitmap) << std::dec << '\n';
}

}  // namespace
}  // namespace bitmap_bench

int main(int argc, char** argv) {
    using namespace bitmap_bench;
    const auto opt = options(argc, argv);
    if (!opt.check_only) {
        cpu_set_t mask;
        CPU_ZERO(&mask);
        if (sched_getaffinity(0, sizeof(mask), &mask) != 0 || CPU_COUNT(&mask) != 1)
            fail("timing requires affinity to exactly one CPU (use taskset -c CPU)");
    }
    const auto pinned_cpu = sched_getcpu();
    // A/A deliberately aliases exactly the old symbol, not a separately linked
    // implementation. It diagnoses run-order/cache/noise, not code-placement.
    const Kernel kernels[2][3] = {
        {old_population, old_population, new_population},
        {old_compress_u32, old_compress_u32, new_compress_u32},
    };
    const char* apis[] = {"population", "compress_u32"};
    for (const auto& api : kernels) {
        if (address(api[0]) != address(api[1]) || address(api[0]) == address(api[2]))
            fail("unexpected old/aa/new symbol aliasing");
    }
    std::cerr << "layout=" << opt.layout << " mode=" << (opt.check_only ? "check" : "timing")
              << " pid=" << getpid() << " initial_cpu=" << pinned_cpu << " rounds="
              << (opt.check_only ? 1 : opt.rounds) << " work=" << opt.work << '\n';
    std::cout << "schema_version,mode,layout,process_id,cpu,api,n,pattern,bit_offset,byte_offset,"
                 "round,position,slot,iterations,elapsed_ns,ns_per_call,expected,return_checksum,"
                 "content_checksum,function_address,timer_address,bitmap_address\n";
    std::size_t checked = 0;
    for (const auto n : lengths) {
        for (const auto* pattern : patterns) {
            for (const auto offset : {std::size_t{0}, std::size_t{7}}) {
                Input input(n, pattern, offset);
                if ((reinterpret_cast<std::uintptr_t>(input.bitmap) & 63) != 1)
                    fail("bitmap address is not 1 mod 64");
                for (unsigned api = 0; api < 2; ++api) {
                    const auto unit = api == 0 ? input.bitmap_len : input.n;
                    const auto iterations = opt.check_only ? 1 :
                        std::clamp<std::size_t>(opt.work / unit, 8, 2000000);
                    const auto rounds = opt.check_only ? 1 : opt.rounds;
                    for (std::size_t round = 0; round < rounds; ++round) {
                        for (unsigned position = 0; position < 3; ++position) {
                            const auto slot = orders[round % orders.size()][position];
                            const auto kernel = kernels[api][slot];
                            input.reset_output();
                            const auto result = invoke(kernel, input);
                            if (result != input.expected.size()) fail("untimed oracle return mismatch");
                            const auto before = input.verify(api == 1);
                            Sample sample{0, result};
                            if (!opt.check_only) {
                                input.reset_output();
                                sample = measure(kernel, input, iterations);
                            }
                            const auto after = input.verify(api == 1);
                            if (before != after) fail("pre/post content checksum mismatch");
                            if (!opt.check_only && sched_getcpu() != pinned_cpu) fail("CPU migration");
                            emit(opt, apis[api], input, round, position, slot, kernel,
                                 iterations, sample, after);
                            ++checked;
                        }
                    }
                }
            }
        }
    }
    if (!std::cout) fail("CSV write failed");
    std::cerr << "PASS rows=" << checked << " (volatile bit oracle, returns, output, sentinels, checksums)\n";
}
