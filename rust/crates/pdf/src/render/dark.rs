//! Turns a page's colours into their dark-page counterparts.
//!
//! Only lightness is inverted, in OKLab, where equal steps look equal. A plain RGB
//! inversion also flips every hue, so red links become cyan and yellow highlights blue.

use super::PageImage;
use std::{array, collections::HashMap, sync::LazyLock};

const PAPER: f64 = 30.0 / 255.0;
/// Short of pure white, which glares in long passages of text.
const INK: f64 = 232.0 / 255.0;

type Rgb = [f64; 3];

/// A rectangle of pixels to leave alone: left, top, right, bottom.
pub type PixelArea = [u32; 4];

static GRAYS: LazyLock<[u8; 256]> = LazyLock::new(|| array::from_fn(|level| to_byte(gray(level as f64 / 255.0))));

pub fn apply(image: &mut PageImage, untouched: &[PixelArea]) {
    // Pages use few distinct colours, so remembering answers beats a precomputed cube.
    let mut known: HashMap<[u8; 3], [u8; 3]> = HashMap::new();
    let width = image.width as usize;
    for (index, pixel) in image.pixels.as_chunks_mut::<4>().0.iter_mut().enumerate() {
        let (x, y) = ((index % width) as u32, (index / width) as u32);
        if untouched.iter().any(|&[l, t, r, b]| x >= l && x < r && y >= t && y < b) {
            continue;
        }
        let source = [pixel[0], pixel[1], pixel[2]];
        let result = if source[0] == source[1] && source[1] == source[2] {
            [GRAYS[source[0] as usize]; 3]
        } else {
            // The lowest bits are invisible and only make the table larger.
            let key = source.map(|part| part & 0xFC);
            *known.entry(key).or_insert_with(|| color(key.map(|v| f64::from(v) / 255.0)).map(to_byte))
        };
        pixel[..3].copy_from_slice(&result);
    }
}

fn gray(level: f64) -> f64 {
    INK - (INK - PAPER) * level
}

fn color(rgb: Rgb) -> Rgb {
    let [lightness, a, b] = oklab(rgb);
    let chroma = a.hypot(b);
    // Greys and colours of the same lightness stay level with each other. Light colours
    // are lifted as well, or a highlight would sink into the paper.
    let level = encoded(lightness.powi(3));
    let target = (decoded(gray(level)).cbrt() + chroma * lightness * lightness).min(0.95);
    in_gamut(target, a, b)
}

/// Gives up saturation, never hue or lightness, when the display cannot show a colour.
fn in_gamut(lightness: f64, a: f64, b: f64) -> Rgb {
    let fits = |c: &Rgb| c.iter().all(|part| (-0.0001..=1.0001).contains(part));
    let mut result = linear(lightness, a, b);
    if !fits(&result) {
        let (mut low, mut high) = (0.0, 1.0);
        for _ in 0..12 {
            let middle = (low + high) / 2.0;
            if fits(&linear(lightness, a * middle, b * middle)) { low = middle } else { high = middle }
        }
        result = linear(lightness, a * low, b * low);
    }
    result.map(|part| encoded(part.clamp(0.0, 1.0)))
}

fn to_byte(value: f64) -> u8 {
    (value * 255.0).round().clamp(0.0, 255.0) as u8
}

fn decoded(v: f64) -> f64 {
    if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
}

fn encoded(v: f64) -> f64 {
    if v <= 0.0031308 { v * 12.92 } else { 1.055 * v.powf(1.0 / 2.4) - 0.055 }
}

fn oklab(rgb: Rgb) -> [f64; 3] {
    let [r, g, b] = rgb.map(decoded);
    let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
    let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
    let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
    [
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    ]
}

fn linear(lightness: f64, a: f64, b: f64) -> Rgb {
    let l = (lightness + 0.3963377774 * a + 0.2158037573 * b).powi(3);
    let m = (lightness - 0.1055613458 * a - 0.0638541728 * b).powi(3);
    let s = (lightness - 0.0894841775 * a - 1.2914855480 * b).powi(3);
    [
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn white_becomes_paper_and_black_becomes_ink() {
        let mut image = PageImage { width: 2, height: 1, pixels: vec![255, 255, 255, 255, 0, 0, 0, 255] };
        apply(&mut image, &[]);
        assert_eq!(image.pixels, [30, 30, 30, 255, 232, 232, 232, 255]);
    }

    #[test]
    fn red_stays_red() {
        let [r, g, b] = color([0.8, 0.1, 0.1]);
        assert!(r > g + 0.2 && r > b + 0.2, "{r} {g} {b}");
    }

    #[test]
    fn photos_are_left_alone() {
        let mut image = PageImage { width: 1, height: 1, pixels: vec![10, 120, 200, 255] };
        apply(&mut image, &[[0, 0, 1, 1]]);
        assert_eq!(image.pixels, [10, 120, 200, 255]);
    }
}
