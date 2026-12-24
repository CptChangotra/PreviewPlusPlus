//! Pictures in formats that browsers do not know.
//!
//! TIFF is read here. HEIC, which iPhones take their photos in, is left to the programs that Fedora
//! has for it, because reading it needs a licence in some countries. Without them the app works as
//! usual and says what is missing.
//!
//! Swift: ImageDocumentLoader.swift, where macOS reads all formats

mod tools;

use image::{ImageDecoder, ImageFormat, ImageReader};
use std::{borrow::Cow, io::Cursor};

#[derive(Debug, thiserror::Error)]
pub enum PictureError {
    #[error(
        "HEIC pictures need a decoder. On Fedora: sudo dnf install libheif-tools, and libheif-freeworld from RPM Fusion"
    )]
    NoDecoder,
    #[error("The picture could not be read: {0}")]
    Unreadable(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Foreign {
    Tiff,
    Heic,
}

impl Foreign {
    /// `None` is a format that browsers know, or no picture at all.
    pub fn detect(path: &str) -> Option<Self> {
        match path.rsplit_once('.')?.1.to_lowercase().as_str() {
            "tif" | "tiff" => Some(Self::Tiff),
            "heic" | "heif" => Some(Self::Heic),
            _ => None,
        }
    }
}

/// What a picture is after [`readable`].
pub fn content_type(picture: &[u8]) -> &'static str {
    if picture.starts_with(b"\x89PNG") { "image/png" } else { "image/jpeg" }
}

/// The picture in a format that every program knows.
pub fn readable<'a>(path: &str, picture: impl Into<Cow<'a, [u8]>>) -> Result<Cow<'a, [u8]>, PictureError> {
    let picture = picture.into();
    match Foreign::detect(path) {
        None => Ok(picture),
        Some(Foreign::Tiff) => from_tiff(&picture).map(Cow::Owned),
        Some(Foreign::Heic) => tools::from_heic(&picture).map(Cow::Owned),
    }
}

fn from_tiff(picture: &[u8]) -> Result<Vec<u8>, PictureError> {
    let read = || -> image::ImageResult<Vec<u8>> {
        let mut decoder = ImageReader::with_format(Cursor::new(picture), ImageFormat::Tiff).into_decoder()?;
        // Cameras and scanners note which way is up.
        let orientation = decoder.orientation()?;
        let mut image = image::DynamicImage::from_decoder(decoder)?;
        image.apply_orientation(orientation);
        // PNG has no fractions.
        let image = match image {
            image::DynamicImage::ImageRgb32F(_) => image.into_rgb8().into(),
            image::DynamicImage::ImageRgba32F(_) => image.into_rgba8().into(),
            image => image,
        };
        let mut png = Vec::new();
        image.write_to(&mut Cursor::new(&mut png), ImageFormat::Png)?;
        Ok(png)
    };
    read().map_err(|error| PictureError::Unreadable(error.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scans_become_pictures_for_browsers() {
        let mut tiff = Vec::new();
        let image = image::RgbImage::from_pixel(3, 2, image::Rgb([200, 10, 20]));
        image.write_to(&mut Cursor::new(&mut tiff), ImageFormat::Tiff).unwrap();

        let png = readable("Scan.TIF", &tiff[..]).unwrap();
        let read = image::load_from_memory_with_format(&png, ImageFormat::Png).unwrap().into_rgb8();
        assert_eq!((read.dimensions(), read.get_pixel(1, 1).0), ((3, 2), [200, 10, 20]));
        assert!(matches!(readable("a.tiff", &b"nothing"[..]), Err(PictureError::Unreadable(_))));
    }

    #[test]
    fn other_files_stay_as_they_are() {
        assert_eq!(&*readable("a.png", &b"anything"[..]).unwrap(), b"anything");
        assert_eq!(Foreign::detect("photo.HEIC"), Some(Foreign::Heic));
        assert_eq!(Foreign::detect("heic"), None);
    }
}
