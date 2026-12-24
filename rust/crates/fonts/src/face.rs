//! One opened font.

use harfrust::{Direction, ShapeOptions, ShaperData, ShaperInstance, UnicodeBuffer};
use kurbo::{BezPath, Point};
use skrifa::{
    FontRef, GlyphId, MetadataProvider,
    instance::{LocationRef, NormalizedCoord, Size},
    outline::{DrawSettings, OutlinePen},
};
use std::{ops::Range, sync::Arc};

pub struct Face {
    pub name: String,
    bytes: Arc<[u8]>,
    index: u32,
    /// Where the sliders of a variable font are.
    coords: Vec<NormalizedCoord>,
    shaping: ShaperData,
    instance: ShaperInstance,
}

/// A glyph with its place, in units of the font.
#[derive(Clone, Debug, PartialEq)]
pub struct Shaped {
    pub id: u32,
    /// The part of the text it stands for. Several glyphs may share it, or one may stand for several letters.
    pub text: Range<usize>,
    pub advance: f64,
    pub dx: f64,
    pub dy: f64,
}

/// In font sizes. The depth is positive.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Height {
    pub ascent: f64,
    pub descent: f64,
    pub leading: f64,
}

impl Face {
    pub fn new(name: &str, bytes: Arc<[u8]>, index: u32, instance: Option<usize>) -> Option<Self> {
        let font = FontRef::from_index(&bytes, index).ok()?;
        let coords = instance
            .and_then(|instance| font.named_instances().get(instance))
            .map(|instance| instance.location().coords().to_vec())
            .unwrap_or_default();
        font.outline_glyphs().format()?;
        let shaping = ShaperData::new(&font);
        let instance = ShaperInstance::from_coords(&font, coords.iter().copied());
        Some(Self { name: name.to_owned(), bytes, index, coords, shaping, instance })
    }

    pub fn bytes(&self) -> &[u8] {
        &self.bytes
    }

    pub fn index(&self) -> u32 {
        self.index
    }

    fn font(&self) -> FontRef<'_> {
        FontRef::from_index(&self.bytes, self.index).expect("it could be opened before")
    }

    fn location(&self) -> LocationRef<'_> {
        LocationRef::new(&self.coords)
    }

    pub fn units_per_em(&self) -> f64 {
        f64::from(self.font().metrics(Size::unscaled(), self.location()).units_per_em).max(1.0)
    }

    pub fn height(&self) -> Height {
        height(&self.font(), self.location())
    }

    pub fn has(&self, char: char) -> bool {
        self.font().charmap().map(char).is_some_and(|glyph| glyph.to_u32() != 0)
    }

    pub fn advance(&self, glyph: u32) -> f64 {
        let metrics = self.font().glyph_metrics(Size::unscaled(), self.location());
        metrics.advance_width(GlyphId::new(glyph)).map_or(0.0, f64::from)
    }

    /// Turns letters of one script into glyphs, from left to right.
    pub fn shape(&self, text: &str, is_backwards: bool) -> Vec<Shaped> {
        let font = self.font();
        let shaper = self.shaping.shaper(&font).instance(Some(&self.instance)).build();
        let mut buffer = UnicodeBuffer::new();
        buffer.push_str(text);
        buffer.guess_segment_properties();
        buffer.set_direction(if is_backwards { Direction::RightToLeft } else { Direction::LeftToRight });
        let glyphs = shaper.shape(buffer, ShapeOptions::new());
        let mut starts: Vec<usize> = glyphs.glyph_infos().iter().map(|info| info.cluster as usize).collect();
        starts.sort_unstable();
        starts.dedup();
        let end_of = |start: usize| starts.iter().copied().find(|next| *next > start).unwrap_or(text.len());
        let infos = glyphs.glyph_infos().iter().zip(glyphs.glyph_positions());
        infos
            .map(|(info, position)| Shaped {
                id: info.glyph_id,
                text: info.cluster as usize..end_of(info.cluster as usize),
                advance: position.x_advance.into(),
                dx: position.x_offset.into(),
                dy: position.y_offset.into(),
            })
            .collect()
    }

    /// The shape of a glyph, in units of the font with y upwards.
    pub fn outline(&self, glyph: u32) -> BezPath {
        let mut pen = Pen::default();
        let font = self.font();
        if let Some(outline) = font.outline_glyphs().get(GlyphId::new(glyph)) {
            let _ = outline.draw(DrawSettings::unhinted(Size::unscaled(), self.location()), &mut pen);
        }
        pen.0
    }
}

/// The height of a line, as browsers see it.
pub fn height(font: &FontRef<'_>, location: LocationRef<'_>) -> Height {
    let metrics = font.metrics(Size::unscaled(), location);
    let share = |part: f32| f64::from(part) / f64::from(metrics.units_per_em).max(1.0);
    Height {
        ascent: share(metrics.ascent),
        descent: share(metrics.descent).abs(),
        leading: share(metrics.leading).max(0.0),
    }
}

impl Height {
    pub fn line(self) -> f64 {
        self.ascent + self.descent + self.leading
    }
}

#[derive(Default)]
struct Pen(BezPath);

impl OutlinePen for Pen {
    fn move_to(&mut self, x: f32, y: f32) {
        self.0.move_to(point(x, y));
    }

    fn line_to(&mut self, x: f32, y: f32) {
        self.0.line_to(point(x, y));
    }

    fn quad_to(&mut self, cx0: f32, cy0: f32, x: f32, y: f32) {
        self.0.quad_to(point(cx0, cy0), point(x, y));
    }

    fn curve_to(&mut self, cx0: f32, cy0: f32, cx1: f32, cy1: f32, x: f32, y: f32) {
        self.0.curve_to(point(cx0, cy0), point(cx1, cy1), point(x, y));
    }

    fn close(&mut self) {
        self.0.close_path();
    }
}

fn point(x: f32, y: f32) -> Point {
    Point::new(x.into(), y.into())
}
