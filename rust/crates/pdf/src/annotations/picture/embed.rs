//! Puts pictures and signatures into the file.

use super::decode;
use crate::{PdfError, Result, pages::raster};
use base64::{Engine, prelude::BASE64_STANDARD};
use image::{
    ColorType, DynamicImage, ImageDecoder, ImageFormat, codecs::jpeg::JpegDecoder, imageops::FilterType,
    metadata::Orientation,
};
use lopdf::{Document, Object, ObjectId, Stream, dictionary};
use std::io::Cursor;

/// Sharp when printed at any size that fits a page, without bloating the file.
const MAX_SIDE: u32 = 2_000;

/// Adds a base64 picture to the document, transparency included.
pub fn embed(document: &mut Document, encoded: &str) -> Result<ObjectId> {
    let bytes = BASE64_STANDARD.decode(encoded.trim()).map_err(|_| PdfError::BadPicture)?;
    if let Some(photo) = photo(&bytes) {
        return Ok(document.add_object(photo));
    }
    add_pixels(document, decode(&bytes).ok_or(PdfError::BadPicture)?)
}

/// Photos keep their own compression, which PDFs know as well.
fn photo(bytes: &[u8]) -> Option<Stream> {
    if image::guess_format(bytes).ok()? != ImageFormat::Jpeg {
        return None;
    }
    let mut decoder = JpegDecoder::new(Cursor::new(bytes)).ok()?;
    let (width, height) = decoder.dimensions();
    let color_space = match decoder.color_type() {
        ColorType::L8 => "DeviceGray",
        ColorType::Rgb8 => "DeviceRGB",
        _ => return None,
    };
    if width.max(height) > MAX_SIDE || decoder.orientation().ok()? != Orientation::NoTransforms {
        return None;
    }
    let dict = dictionary! {
        "Type" => "XObject",
        "Subtype" => "Image",
        "Width" => i64::from(width),
        "Height" => i64::from(height),
        "ColorSpace" => color_space,
        "BitsPerComponent" => 8,
        "Filter" => "DCTDecode",
    };
    Some(Stream::new(dict, bytes.to_vec()).with_compression(false))
}

fn add_pixels(document: &mut Document, mut picture: DynamicImage) -> Result<ObjectId> {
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
