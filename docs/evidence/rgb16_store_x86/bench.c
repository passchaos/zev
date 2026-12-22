#define _GNU_SOURCE
#include <inttypes.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define INPUT_MAX (16 * 4096)
#define STORAGE_GAP 32
#define ROUNDS 24
#define WARMUP 4

typedef void (*kernel)(const uint16_t *, const uint16_t *, const uint16_t *, uint16_t *, size_t);
extern void baseline_rgb16_all(const uint16_t *, const uint16_t *, const uint16_t *, uint16_t *, size_t);
extern void selects_rgb16_all(const uint16_t *, const uint16_t *, const uint16_t *, uint16_t *, size_t);
extern void zev_rgb16_all(const uint16_t *, const uint16_t *, const uint16_t *, uint16_t *, size_t);
extern void highway_rgb16_all(const uint16_t *, const uint16_t *, const uint16_t *, uint16_t *, size_t);

static _Alignas(64) uint16_t input[3][INPUT_MAX + 2 * STORAGE_GAP];
static _Alignas(64) uint16_t output[3 * INPUT_MAX + 2 * STORAGE_GAP + 1];
static uint16_t expected[3 * INPUT_MAX];

static uint64_t nanoseconds(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC_RAW, &now)) abort();
    return (uint64_t)now.tv_sec * 1000000000 + now.tv_nsec;
}

static uint64_t hash_words(const uint16_t *words, size_t count) {
    uint64_t hash = UINT64_C(0xcbf29ce484222325);
    for (size_t i = 0; i < count; ++i) {
        hash = (hash ^ (words[i] & 255)) * UINT64_C(0x100000001b3);
        hash = (hash ^ (words[i] >> 8)) * UINT64_C(0x100000001b3);
    }
    return hash;
}

int main(void) {
    const size_t counts[] = {1, 8, 64, 512, 4096};
    const kernel kernels[] = {baseline_rgb16_all, selects_rgb16_all, zev_rgb16_all, highway_rgb16_all};
    const char *labels[] = {"baseline", "selects", "candidate", "highway"};
    const int nmodes = sizeof(kernels) / sizeof(kernels[0]);
    uint32_t state = 0x63fc034a;
    for (size_t ch = 0; ch < 3; ++ch) {
        for (size_t i = 0; i < INPUT_MAX + 2 * STORAGE_GAP; ++i) {
            state = state * UINT32_C(1664525) + UINT32_C(1013904223);
            input[ch][i] = state >> 16;
        }
    }
    puts("blocks,offset,round,position,mode,iterations,ns,input_hash,output_hash");
    for (size_t gap = 0; gap <= 1; ++gap) {
        const uint16_t *r = input[0] + STORAGE_GAP + gap;
        const uint16_t *g = input[1] + STORAGE_GAP + gap;
        const uint16_t *b = input[2] + STORAGE_GAP + gap;
        uint16_t *dst = output + STORAGE_GAP + gap;
        for (size_t j = 0; j < sizeof(counts) / sizeof(counts[0]); ++j) {
            const size_t blocks = counts[j];
            const size_t frames = blocks * 16;
            const size_t iterations = (1u << 19) / blocks;
            for (size_t i = 0; i < frames; ++i) {
                expected[3 * i] = r[i];
                expected[3 * i + 1] = g[i];
                expected[3 * i + 2] = b[i];
            }
            const uint64_t input_hash = hash_words(expected, 3 * frames);
            for (int round = -WARMUP; round < ROUNDS; ++round) {
                for (int position = 0; position < nmodes; ++position) {
                    const int mode = (round + WARMUP + ((round & 1) ? nmodes - 1 - position : position)) % nmodes;
                    memset(dst - STORAGE_GAP, 0xcc, (3 * frames + 2 * STORAGE_GAP) * sizeof(uint16_t));
                    const uint64_t begin = nanoseconds();
                    for (size_t i = 0; i < iterations; ++i) kernels[mode](r, g, b, dst, blocks);
                    const uint64_t elapsed = nanoseconds() - begin;
                    if (memcmp(expected, dst, 3 * frames * sizeof(uint16_t))) abort();
                    for (size_t i = 0; i < STORAGE_GAP; ++i) {
                        if (dst[(ptrdiff_t)i - STORAGE_GAP] != 0xcccc || dst[3 * frames + i] != 0xcccc) abort();
                    }
                    const uint64_t output_hash = hash_words(dst, 3 * frames);
                    if (output_hash != input_hash) abort();
                    if (round >= 0) printf("%zu,%zu,%d,%d,%s,%zu,%" PRIu64 ",%016" PRIx64 ",%016" PRIx64 "\n",
                        blocks, gap, round, position, labels[mode], iterations, elapsed, input_hash, output_hash);
                }
            }
        }
    }
}
