//! Turns the picture of a page dark.

use super::PageImage;
use model::pdf::on_dark_page;
use std::{array, collections::HashMap, sync::LazyLock};

/// A rectangle of pixels to leave alone: left, top, right, bottom.
pub type PixelArea = [u32; 4];

static GRAYS: LazyLock<[u8; 256]> = LazyLock::new(|| array::from_fn(|level| dark([level as u8; 3])[0]));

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
            *known.entry(key).or_insert_with(|| dark(key))
        };
        pixel[..3].copy_from_slice(&result);
    }
}

fn dark(rgb: [u8; 3]) -> [u8; 3] {
    on_dark_page(rgb.map(|part| f64::from(part) / 255.0)).map(|part| (part * 255.0).round().clamp(0.0, 255.0) as u8)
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
    fn photos_are_left_alone() {
        let mut image = PageImage { width: 1, height: 1, pixels: vec![10, 120, 200, 255] };
        apply(&mut image, &[[0, 0, 1, 1]]);
        assert_eq!(image.pixels, [10, 120, 200, 255]);
    }
}
