//! Finds the photos on a page, which dark pages must not invert.

use super::{PageImage, dark::PixelArea};
use crate::text::PageScan;
use hayro::hayro_syntax::page::Page;

/// An image with more blank paper than this is a scan or a diagram, and is adapted with the page.
const PAPER_SHARE: f64 = 0.45;
const PAPER_LEVEL: u8 = 235;

pub fn find(page: &Page<'_>, scale: f32, image: &PageImage) -> Vec<PixelArea> {
    let pixels = |value: f64, limit: u32| (value * f64::from(scale)).round().clamp(0.0, f64::from(limit)) as u32;
    PageScan::of(page)
        .images
        .iter()
        .map(|area| {
            [
                pixels(area.x, image.width),
                pixels(area.y, image.height),
                pixels(area.right(), image.width),
                pixels(area.bottom(), image.height),
            ]
        })
        .filter(|&area| !is_mostly_paper(image, area))
        .collect()
}

fn is_mostly_paper(image: &PageImage, [left, top, right, bottom]: PixelArea) -> bool {
    let (mut paper, mut total) = (0u32, 0u32);
    // Every third pixel in both directions is plenty to judge by.
    for y in (top..bottom).step_by(3) {
        for x in (left..right).step_by(3) {
            let start = (y as usize * image.width as usize + x as usize) * 4;
            total += 1;
            paper += u32::from(image.pixels[start..start + 3].iter().all(|&part| part >= PAPER_LEVEL));
        }
    }
    total == 0 || f64::from(paper) / f64::from(total) > PAPER_SHARE
}
