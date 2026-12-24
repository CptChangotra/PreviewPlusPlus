//! Pages to pixels.

mod dark;
mod photos;

use hayro::{
    PixmapSettings, RenderCache, RenderSettings,
    hayro_interpret::InterpreterSettings,
    hayro_syntax::page::Page,
    vello_cpu::{
        color::palette::css::{TRANSPARENT, WHITE},
        peniko::ImageAlphaType,
    },
};
use image::{ExtendedColorType, ImageEncoder, codecs::png};

/// Bounds memory for poster-sized pages and extreme zoom.
const MAX_SIDE: f32 = 6_000.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RenderOptions {
    /// Pixels per PDF point.
    pub scale: f32,
    /// Light text on a dark page, with photos left as they are.
    pub dark: bool,
}

/// Opaque RGBA pixels.
pub struct PageImage {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

pub fn page(page: &Page<'_>, options: RenderOptions) -> PageImage {
    let (width, height) = page.render_dimensions();
    let scale = options.scale.max(0.05).min(MAX_SIDE / width.max(height));
    let pixmap = hayro::render(
        page,
        &RenderCache::new(),
        &InterpreterSettings::default(),
        &RenderSettings::default(),
        &PixmapSettings { x_scale: scale, y_scale: scale, bg_color: WHITE },
    );
    let mut image = PageImage {
        width: pixmap.width().into(),
        height: pixmap.height().into(),
        pixels: pixmap.data_as_u8_slice().to_vec(),
    };
    if options.dark {
        let photos = photos::find(page, scale, &image);
        dark::apply(&mut image, &photos);
    }
    image
}

/// A page without paper, one pixel per point.
pub fn transparent(page: &Page<'_>) -> PageImage {
    let (width, height) = page.render_dimensions();
    let scale = (MAX_SIDE / width.max(height)).min(1.0);
    let pixmap = hayro::render(
        page,
        &RenderCache::new(),
        &InterpreterSettings::default(),
        &RenderSettings::default(),
        &PixmapSettings { x_scale: scale, y_scale: scale, bg_color: TRANSPARENT },
    );
    let (width, height) = (pixmap.width().into(), pixmap.height().into());
    PageImage { width, height, pixels: pixmap.take_rgba8(ImageAlphaType::Alpha) }
}

impl PageImage {
    pub fn to_png(&self) -> Vec<u8> {
        let mut out = Vec::new();
        // Pages are shown once and cached, so a fast encode beats a small file.
        png::PngEncoder::new_with_quality(&mut out, png::CompressionType::Fast, png::FilterType::Up)
            .write_image(&self.pixels, self.width, self.height, ExtendedColorType::Rgba8)
            .expect("the buffer matches the page's dimensions");
        out
    }
}
