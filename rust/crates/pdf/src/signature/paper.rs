//! Takes the paper out of a photo.

use image::{Rgba, RgbaImage};

/// How bright the paper is, in each cell of a coarse grid.
struct Paper {
    cell: u32,
    columns: u32,
    rows: u32,
    levels: Vec<f32>,
}

/// Compares each pixel with the paper around it rather than with one fixed white, so a photo
/// with a shadow across the page still comes out clean.
pub fn remove_paper(picture: &mut RgbaImage) {
    let Some(paper) = Paper::of(picture) else { return };
    for (x, y, pixel) in picture.enumerate_pixels_mut() {
        let level = paper.at(x, y);
        let Rgba([r, g, b, _]) = *pixel;
        // Coloured ink can be nearly as bright as the paper, so its darkest part decides.
        let difference = 1.0 - (f32::from(r.min(g).min(b)) / level).min(1.0);
        let t = ((difference - 0.14) / 0.36).clamp(0.0, 1.0);
        let alpha = t * t * (3.0 - 2.0 * t);
        // Takes the paper back out of half-covered pixels.
        let ink = |part: u8| {
            if alpha == 0.0 { 0 } else { ((f32::from(part) - (1.0 - alpha) * level) / alpha).clamp(0.0, 255.0) as u8 }
        };
        *pixel = Rgba([ink(r), ink(g), ink(b), (alpha * 255.0) as u8]);
    }
}

impl Paper {
    /// `None` for a drawing on a dark background, which has no paper to remove.
    fn of(picture: &RgbaImage) -> Option<Self> {
        const DARKEST: f32 = 110.0;
        let (width, height) = picture.dimensions();
        let cell = (width.max(height) / 24).max(24);
        let (columns, rows) = (width.div_ceil(cell), height.div_ceil(cell));
        let mut histograms = vec![[0_u32; 256]; (columns * rows) as usize];
        for (x, y, pixel) in picture.enumerate_pixels() {
            histograms[(y / cell * columns + x / cell) as usize][luminance(pixel)] += 1;
        }
        let mut levels: Vec<f32> = histograms.iter().map(paper_level).collect();
        let mut sorted = levels.clone();
        sorted.sort_by(f32::total_cmp);
        if sorted[sorted.len() / 2] < DARKEST {
            return None;
        }
        // A cell full of ink says nothing about the paper below.
        let least = sorted[sorted.len() - 1] * 0.45;
        levels.iter_mut().for_each(|level| *level = level.max(least));
        Some(Self { cell, columns, rows, levels })
    }

    /// Between the middles of the cells, the level changes smoothly.
    fn at(&self, x: u32, y: u32) -> f32 {
        let place = |at: u32, count: u32| {
            let place = ((at as f32 + 0.5) / self.cell as f32 - 0.5).clamp(0.0, (count - 1) as f32);
            (place as u32, (place as u32 + 1).min(count - 1), place.fract())
        };
        let (left, right, dx) = place(x, self.columns);
        let (above, below, dy) = place(y, self.rows);
        let level = |column: u32, row: u32| self.levels[(row * self.columns + column) as usize];
        let top = level(left, above) * (1.0 - dx) + level(right, above) * dx;
        let bottom = level(left, below) * (1.0 - dx) + level(right, below) * dx;
        (top * (1.0 - dy) + bottom * dy).max(1.0)
    }
}

/// Ink covers the darker part of a cell, so its brighter quarter is the paper.
fn paper_level(histogram: &[u32; 256]) -> f32 {
    let mut rest = histogram.iter().sum::<u32>() / 4;
    let mut level = 255;
    while level > 0 && rest >= histogram[level] {
        rest -= histogram[level];
        level -= 1;
    }
    level as f32
}

fn luminance(Rgba([r, g, b, _]): &Rgba<u8>) -> usize {
    (usize::from(*r) * 54 + usize::from(*g) * 183 + usize::from(*b) * 19) >> 8
}
