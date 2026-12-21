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
