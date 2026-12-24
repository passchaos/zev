// Host-only stronger comparison, retaining ordered f64/BF16 semantics.
use fearless_simd::{dispatch, prelude::*, Level, f32x4, f32x8, f64x8, u16x8, u32x8};
use std::sync::OnceLock;
static LEVEL: OnceLock<Level> = OnceLock::new();

#[inline(always)]
fn means<S: Simd>(simd: S, words: &[u16], tokens: &[u32], width: usize, out: &mut [f32]) -> usize {
    if width == 0 || tokens.is_empty() || words.len() % width != 0 || out.len() < width { return 0; }
    if tokens.iter().any(|&id| id as usize >= words.len() / width) { return 0; }
    let count = f64x8::splat(simd, tokens.len() as f64);
    let mut column = 0;
    while width - column >= 8 {
        let mut total = f64x8::splat(simd, 0.0);
        for &token in tokens {
            let row = &words[token as usize * width + column..];
            let (lo, hi) = u16x8::from_slice(simd, &row[..8]).widen();
            let lo: f32x4<S> = (lo << 16).bitcast();
            let hi: f32x4<S> = (hi << 16).bitcast();
            let (a,b) = lo.widen();
            let (c,d) = hi.widen();
            total = total + a.combine(b).combine(c.combine(d));
        }
        let (lo,hi) = (total / count).split();
        let mean: f32x8<S> = lo.narrow(hi);
        let bits: u32x8<S> = mean.bitcast();
        let rounded = (bits + u32x8::splat(simd, 0x7fff) + ((bits >> 16) & u32x8::splat(simd, 1))) & u32x8::splat(simd, 0xffff0000);
        let value: f32x8<S> = rounded.bitcast();
        value.store_slice(&mut out[column..column+8]);
        column += 8;
    }
    while column < width {
        let mut total = 0.0;
        for &token in tokens { total += f32::from_bits(u32::from(words[token as usize*width+column]) << 16) as f64; }
        let bits = (total / tokens.len() as f64) as f32;
        let bits = bits.to_bits();
        out[column] = f32::from_bits(bits.wrapping_add(0x7fff).wrapping_add((bits >> 16) & 1) & 0xffff0000);
        column += 1;
    }
    width
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn zev_fs_vector8(words: *const u16, wn: usize, tokens: *const u32, tn: usize, width: usize, out: *mut f32, on: usize) -> usize {
    let words = unsafe {std::slice::from_raw_parts(words,wn)};
    let tokens = unsafe {std::slice::from_raw_parts(tokens,tn)};
    let out = unsafe {std::slice::from_raw_parts_mut(out,on)};
    dispatch!(*LEVEL.get().expect("prepare before timing"), simd => means(simd,words,tokens,width,out))
}
#[unsafe(no_mangle)]
pub extern "C" fn zev_fs_vector_prepare() { LEVEL.get_or_init(Level::new); }
