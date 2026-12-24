//! Turns a photo or a scan of a signature into a transparent picture of only its ink
//! (Swift: SignatureImage.swift).

mod paper;

use crate::{PageImage, PdfError, Result, annotations::decode_picture};
use image::imageops::{self, FilterType};
use paper::remove_paper;

const LARGEST_SIDE: u32 = 1600;

/// Pictures that are transparent already keep that. All others lose their paper.
pub fn import(bytes: &[u8]) -> Result<PageImage> {
    let picture = decode_picture(bytes).ok_or(PdfError::UnknownPicture)?;
    let is_large = picture.width().max(picture.height()) > LARGEST_SIDE;
    let picture = if is_large { picture.resize(LARGEST_SIDE, LARGEST_SIDE, FilterType::Triangle) } else { picture };
    let mut picture = picture.to_rgba8();
    let clear = picture.pixels().filter(|pixel| pixel[3] < 250).count();
    if clear * 100 < picture.len() / 4 {
        remove_paper(&mut picture);
    }
    let (x, y, width, height) = ink_bounds(&picture).ok_or(PdfError::NoSignature)?;
    let ink = imageops::crop_imm(&picture, x, y, width, height).to_image();
    Ok(PageImage { width, height, pixels: ink.into_raw() })
}

/// The smallest part with all visible ink in it, with a little room around it.
fn ink_bounds(picture: &image::RgbaImage) -> Option<(u32, u32, u32, u32)> {
    const VISIBLE: u8 = 40;
    let ink = || picture.enumerate_pixels().filter(|(.., pixel)| pixel[3] > VISIBLE);
    let (left, right) = (ink().map(|(x, ..)| x).min()?, ink().map(|(x, ..)| x).max()?);
    let (top, bottom) = (ink().map(|(_, y, _)| y).min()?, ink().map(|(_, y, _)| y).max()?);
    let margin = ((right - left).max(bottom - top) / 50).max(2);
    let (x, y) = (left.saturating_sub(margin), top.saturating_sub(margin));
    let (end_x, end_y) = ((right + 1 + margin).min(picture.width()), (bottom + 1 + margin).min(picture.height()));
    Some((x, y, end_x - x, end_y - y))
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageFormat, Rgba, RgbaImage};
    use std::io::Cursor;

    fn png(picture: &RgbaImage) -> Vec<u8> {
        let mut bytes = Cursor::new(Vec::new());
        picture.write_to(&mut bytes, ImageFormat::Png).unwrap();
        bytes.into_inner()
    }

    /// Paper with a shadow over its right side, and a blue line on it.
    fn photo() -> RgbaImage {
        RgbaImage::from_fn(300, 120, |x, y| {
            let paper = 240 - (x / 4) as u8;
            let is_ink = (100..200).contains(&x) && (58..62).contains(&y);
            Rgba(if is_ink { [20, 30, 120, 255] } else { [paper, paper, paper, 255] })
        })
    }

    #[test]
    fn paper_disappears_and_ink_stays() {
        let found = import(&png(&photo())).unwrap();
        assert_eq!((found.width, found.height), (104, 8));
        let pixel = |x: usize, y: usize| &found.pixels[(y * found.width as usize + x) * 4..][..4];
        assert_eq!(pixel(0, 0)[3], 0);
        let ink = pixel(50, 4);
        assert!(ink[3] > 250 && ink[2] > 100 && ink[0] < 40, "{ink:?}");
    }

    #[test]
    fn transparent_pictures_are_only_cropped() {
        let faint = Rgba([255, 255, 0, 100]);
        let picture = RgbaImage::from_fn(200, 100, |x, y| if x < 20 && y < 20 { faint } else { Rgba([0, 0, 0, 0]) });
        let found = import(&png(&picture)).unwrap();
        assert_eq!((found.width, found.height, &found.pixels[..4]), (22, 22, &faint.0[..]));
    }

    #[test]
    fn says_what_is_wrong() {
        assert!(matches!(import(b"words"), Err(PdfError::UnknownPicture)));
        let blank = RgbaImage::from_pixel(60, 60, Rgba([250, 250, 250, 255]));
        assert!(matches!(import(&png(&blank)), Err(PdfError::NoSignature)));
    }
}
