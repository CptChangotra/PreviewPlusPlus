//! Images inside PDFs, compressed without loss.

use crate::Result;
use flate2::{Compression, write::ZlibEncoder};
use lopdf::{Stream, dictionary};
use std::io::Write;

#[derive(Clone, Copy)]
pub enum Channels {
    Gray = 1,
    Rgb = 3,
}

pub fn image_stream(width: u32, height: u32, channels: Channels, samples: &[u8]) -> Result<Stream> {
    let per_pixel = channels as usize;
    let row_length = width as usize * per_pixel;
    let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
    let mut above = vec![0; row_length];
    let mut row = Vec::with_capacity(row_length + 1);
    for samples in samples.chunks_exact(row_length) {
        // Storing differences to the row above makes flat areas of a page almost free.
        row.clear();
        row.push(2);
        row.extend(samples.iter().zip(&above).map(|(sample, above)| sample.wrapping_sub(*above)));
        encoder.write_all(&row)?;
        above.copy_from_slice(samples);
    }
    let color_space = match channels {
        Channels::Gray => "DeviceGray",
        Channels::Rgb => "DeviceRGB",
    };
    let dict = dictionary! {
        "Type" => "XObject",
        "Subtype" => "Image",
        "Width" => i64::from(width),
        "Height" => i64::from(height),
        "ColorSpace" => color_space,
        "BitsPerComponent" => 8,
        "Filter" => "FlateDecode",
        "DecodeParms" => dictionary! {
            "Predictor" => 15,
            "Colors" => per_pixel as i64,
            "BitsPerComponent" => 8,
            "Columns" => i64::from(width),
        },
    };
    Ok(Stream::new(dict, encoder.finish()?).with_compression(false))
}
