//! True redaction.
//!
//! The result is a new file made only of page images whose marked pixels were
//! overwritten first. Text, annotations, attachments and metadata never cross over,
//! so there is nothing left underneath to recover.

use crate::{
    PageImage, PdfError, PdfFile, RenderOptions, Result, create,
    pages::raster::{self, Channels},
};
use lopdf::{Document, ObjectId, Stream, dictionary};
use model::pdf::{PageSize, Rect, RedactionMark};

/// 216 dpi: crisp on screen and in print.
const SCALE: f64 = 3.0;
const MAX_SIDE: f64 = 5_000.0;

pub fn export(file: &PdfFile, marks: &[RedactionMark]) -> Result<Vec<u8>> {
    let sizes = file.page_sizes();
    // Checked first: a mark that hides nothing must not produce a file that looks redacted.
    if marks.is_empty() || !marks.iter().all(|mark| sizes.get(mark.page).is_some_and(|size| is_visible(mark, size))) {
        return Err(PdfError::BadRedaction);
    }
    let mut document = Document::with_version("1.7");
    let mut pages = Vec::with_capacity(sizes.len());
    for (index, size) in sizes.iter().enumerate() {
        let scale = SCALE.min(MAX_SIDE / size.width.max(size.height));
        let mut image = file.render(index, RenderOptions { scale: scale as f32, dark: false })?;
        for mark in marks.iter().filter(|mark| mark.page == index) {
            black_out(&mut image, &mark.rect, scale);
        }
        pages.push(image_page(&mut document, &image, size)?);
    }
    create::finish(document, pages)
}

fn is_visible(mark: &RedactionMark, size: &PageSize) -> bool {
    let Rect { x, y, width, height } = mark.rect;
    [x, y, width, height].iter().all(|value| value.is_finite())
        && width > 0.0
        && height > 0.0
        && x < size.width
        && y < size.height
        && mark.rect.right() > 0.0
        && mark.rect.bottom() > 0.0
}

/// Covers one pixel more on every side, so no softened edge of a letter survives.
fn black_out(image: &mut PageImage, rect: &Rect, scale: f64) {
    let low = |value: f64| ((value * scale).floor() - 1.0).max(0.0) as usize;
    let high = |value: f64, limit: u32| ((value * scale).ceil() + 1.0).clamp(0.0, f64::from(limit)) as usize;
    let (left, right) = (low(rect.x), high(rect.right(), image.width));
    let row_length = image.width as usize * 4;
    for y in low(rect.y)..high(rect.bottom(), image.height) {
        let row = y * row_length;
        for pixel in image.pixels[row + left * 4..row + right * 4].as_chunks_mut::<4>().0 {
            pixel.copy_from_slice(&[0, 0, 0, 255]);
        }
    }
}

fn image_page(document: &mut Document, image: &PageImage, size: &PageSize) -> Result<ObjectId> {
    let colors: Vec<u8> =
        image.pixels.as_chunks::<4>().0.iter().flat_map(|pixel| [pixel[0], pixel[1], pixel[2]]).collect();
    let picture = document.add_object(raster::image_stream(image.width, image.height, Channels::Rgb, &colors)?);
    let draw = format!("{} 0 0 {} 0 0 cm /Page Do", size.width, size.height);
    let content = document.add_object(Stream::new(dictionary! {}, draw.into_bytes()));
    Ok(document.add_object(dictionary! {
        "Type" => "Page",
        "MediaBox" => vec![0.into(), 0.into(), (size.width as f32).into(), (size.height as f32).into()],
        "Resources" => dictionary! { "XObject" => dictionary! { "Page" => picture } },
        "Contents" => content,
    }))
}
