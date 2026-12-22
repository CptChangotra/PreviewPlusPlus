//! Embeds pictures and signatures.

use crate::{PdfError, Result, pages::raster};
use base64::{Engine, prelude::BASE64_STANDARD};
use image::imageops::FilterType;
use lopdf::{Document, Object, ObjectId};

/// Sharp when printed at any size that fits a page, without bloating the file.
const MAX_SIDE: u32 = 2_000;

/// Adds a base64 picture to the document, transparency included.
pub fn embed(document: &mut Document, encoded: &str) -> Result<ObjectId> {
    let bytes = BASE64_STANDARD.decode(encoded.trim()).map_err(|_| PdfError::BadPicture)?;
    let mut picture = image::load_from_memory(&bytes).map_err(|_| PdfError::BadPicture)?;
    if picture.width().max(picture.height()) > MAX_SIDE {
        picture = picture.resize(MAX_SIDE, MAX_SIDE, FilterType::Lanczos3);
    }
    let picture = picture.to_rgba8();
    let (width, height) = picture.dimensions();
    let opaque = picture.pixels().all(|pixel| pixel[3] == 255);
    let (mut colors, mut alpha) = (Vec::new(), Vec::new());
    for pixel in picture.pixels() {
        colors.extend_from_slice(&pixel.0[..3]);
        alpha.push(pixel[3]);
    }
    let mut stream = raster::image_stream(width, height, raster::Channels::Rgb, &colors)?;
    if !opaque {
        let mask = document.add_object(raster::image_stream(width, height, raster::Channels::Gray, &alpha)?);
        stream.dict.set("SMask", Object::Reference(mask));
    }
    Ok(document.add_object(stream))
}
