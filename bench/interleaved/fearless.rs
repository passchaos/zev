use fearless_simd::{dispatch, prelude::*, u8x16, Level};

#[inline(always)]
fn swap<S: Simd>(simd: S, src: &[u8], dst: &mut [u8]) -> usize {
    let frames = src.len().min(dst.len()) / 4;
    let mut offset = 0;
    while frames - offset >= 16 {
        let [r, g, b, a] = u8x16::load_four_interleaved(simd, &src[offset * 4..offset * 4 + 64]);
        u8x16::store_four_interleaved([b, g, r, a], &mut dst[offset * 4..offset * 4 + 64]);
        offset += 16;
    }
    for i in offset..frames {
        dst[i * 4..i * 4 + 4].copy_from_slice(&[src[i * 4 + 2], src[i * 4 + 1], src[i * 4], src[i * 4 + 3]]);
    }
    frames * 4
}

#[unsafe(no_mangle)]
#[inline(never)]
pub unsafe extern "C" fn zev_layout_fearless(src: *const u8, len: usize, dst: *mut u8, capacity: usize) -> usize {
    let input = unsafe { core::slice::from_raw_parts(src, len) };
    let output = unsafe { core::slice::from_raw_parts_mut(dst, capacity) };
    let level = Level::baseline();
    dispatch!(level, simd => swap(simd, input, output))
}
