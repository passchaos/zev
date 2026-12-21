use fearless_simd::{dispatch, prelude::*, Level};
use std::sync::OnceLock;

#[inline(always)]
fn count<S: Simd>(simd: S, bytes: &[u8]) -> usize {
    let mask = S::u8s::splat(simd, 0xc0);
    let continuation = S::u8s::splat(simd, 0x80);
    let mut chunks = bytes.chunks_exact(S::u8s::LEN);
    let mut result = 0;
    for chunk in &mut chunks {
        let values = S::u8s::from_slice(simd, chunk);
        result += (values & mask).simd_ne(continuation).to_bitmask().count_ones() as usize;
    }
    for byte in chunks.remainder() {
        result += usize::from(byte & 0xc0 != 0x80);
    }
    result
}

static LEVEL: OnceLock<Level> = OnceLock::new();

#[inline(always)]
fn decode(word: u16) -> f64 {
    f32::from_bits(u32::from(word) << 16) as f64
}
#[inline(always)]
fn round_bf16(value: f64) -> f32 {
    let bits = (value as f32).to_bits();
    f32::from_bits(bits.wrapping_add(0x7fff).wrapping_add((bits >> 16) & 1) & 0xffff0000)
}
#[inline(always)]
fn means<S: Simd>(simd: S, words: &[u16], tokens: &[u32], width: usize, output: &mut [f32]) -> usize {
    if width == 0 || tokens.is_empty() || words.len() % width != 0 || output.len() < width { return 0; }
    if tokens.iter().any(|&id| id as usize >= words.len() / width) { return 0; }
    let lanes = S::f64s::LEN;
    assert!(lanes <= 8);
    let count = S::f64s::splat(simd, tokens.len() as f64);
    let mut scratch = [0.0; 8];
    let mut column = 0;
    while width - column >= lanes {
        let mut total = S::f64s::splat(simd, 0.0);
        for &token in tokens {
            for lane in 0..lanes { scratch[lane] = decode(words[token as usize * width + column + lane]); }
            total = total + S::f64s::from_slice(simd, &scratch[..lanes]);
        }
        (total / count).store_slice(&mut scratch[..lanes]);
        for lane in 0..lanes { output[column + lane] = round_bf16(scratch[lane]); }
        column += lanes;
    }
    while column < width {
        let mut total = 0.0;
        for &token in tokens { total += decode(words[token as usize * width + column]); }
        output[column] = round_bf16(total / tokens.len() as f64);
        column += 1;
    }
    width
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn zev_fs_means_dynamic(words: *const u16, words_len: usize, tokens: *const u32, token_len: usize, width: usize, out: *mut f32, out_len: usize) -> usize {
    let words = unsafe { std::slice::from_raw_parts(words, words_len) };
    let tokens = unsafe { std::slice::from_raw_parts(tokens, token_len) };
    let out = unsafe { std::slice::from_raw_parts_mut(out, out_len) };
    let level = *LEVEL.get().expect("prepare before timing");
    dispatch!(level, simd => means(simd, words, tokens, width, out))
}

#[cfg(target_arch = "aarch64")]
#[unsafe(no_mangle)]
#[target_feature(enable = "neon")]
pub unsafe extern "C" fn zev_fs_means_static(words: *const u16, words_len: usize, tokens: *const u32, token_len: usize, width: usize, out: *mut f32, out_len: usize) -> usize {
    means(fearless_simd::Neon::assume_supported(), unsafe { std::slice::from_raw_parts(words, words_len) }, unsafe { std::slice::from_raw_parts(tokens, token_len) }, width, unsafe { std::slice::from_raw_parts_mut(out, out_len) })
}

#[cfg(target_arch = "x86_64")]
#[unsafe(no_mangle)]
#[target_feature(enable = "sse2,fxsr")]
pub unsafe extern "C" fn zev_fs_means_static(words: *const u16, words_len: usize, tokens: *const u32, token_len: usize, width: usize, out: *mut f32, out_len: usize) -> usize {
    means(fearless_simd::Sse2::assume_supported(), unsafe { std::slice::from_raw_parts(words, words_len) }, unsafe { std::slice::from_raw_parts(tokens, token_len) }, width, unsafe { std::slice::from_raw_parts_mut(out, out_len) })
}

#[unsafe(no_mangle)]
pub extern "C" fn zev_fs_prepare() {
    LEVEL.get_or_init(Level::new);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn zev_fs_dynamic(bytes: *const u8, len: usize) -> usize {
    // The benchmark owns an allocation even for empty slices.
    let bytes = unsafe { std::slice::from_raw_parts(bytes, len) };
    let level = *LEVEL.get().expect("prepare the SIMD level before timing");
    dispatch!(level, simd => count(simd, bytes))
}

// The static entry's feature is the platform baseline, so the benchmark can
// call this C ABI without a second probe on these two architectures.
#[cfg(target_arch = "aarch64")]
#[unsafe(no_mangle)]
#[target_feature(enable = "neon")]
pub unsafe extern "C" fn zev_fs_static(bytes: *const u8, len: usize) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(bytes, len) };
    count(fearless_simd::Neon::assume_supported(), bytes)
}

#[cfg(target_arch = "x86_64")]
#[unsafe(no_mangle)]
#[target_feature(enable = "sse2,fxsr")]
pub unsafe extern "C" fn zev_fs_static(bytes: *const u8, len: usize) -> usize {
    let bytes = unsafe { std::slice::from_raw_parts(bytes, len) };
    count(fearless_simd::Sse2::assume_supported(), bytes)
}
