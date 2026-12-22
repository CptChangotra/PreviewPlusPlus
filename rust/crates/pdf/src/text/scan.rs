//! Runs a page's drawing instructions without drawing, noting glyphs and images.

use hayro::{
    hayro_interpret::{
        BlendMode, ClipPath, Context, Device, DrawMode, DrawProps, Image, ImageDrawProps, InterpreterCache,
        InterpreterSettings, RenderContent, SoftMask,
        font::{Glyph, GlyphRun},
        interpret_page,
        util::TransformExt,
    },
    hayro_syntax::page::Page,
    kurbo::{Affine, BezPath, Point as KurboPoint, Rect as KurboRect},
};
use model::pdf::{Point, Rect};

/// Everything of interest on a page, in page space and drawing order.
#[derive(Default)]
pub struct PageScan {
    pub glyphs: Vec<PlacedGlyph>,
    pub images: Vec<Rect>,
}

pub struct PlacedGlyph {
    pub text: String,
    /// The start of the glyph on its baseline.
    pub origin: Point,
    pub bounds: Rect,
    /// Font size as it appears on the page.
    pub size: f64,
}

impl PageScan {
    pub fn of<'a>(page: &'a Page<'a>) -> Self {
        let (width, height) = page.render_dimensions();
        let cache = InterpreterCache::new();
        let settings = InterpreterSettings { render_content: RenderContent::PAGE, ..Default::default() };
        let mut context = Context::new(
            page.initial_transform(true).to_kurbo(),
            KurboRect::new(0.0, 0.0, width.into(), height.into()),
            &cache,
            page.xref(),
            settings,
        );
        let mut scan = Self::default();
        interpret_page(page, &mut context, &mut scan);
        scan
    }
}

impl<'a> Device<'a> for PageScan {
    fn draw_glyph_run(&mut self, run: &GlyphRun<'_, 'a>, props: DrawProps<'a>, _: &DrawMode) {
        for glyph in run.glyphs() {
            let Some(text) = glyph.as_unicode().map(unicode) else { continue };
            let advance = match &**glyph {
                Glyph::Outline(outline) => outline.advance_width(),
                Glyph::Type3(glyph) => glyph.advance_width(),
            };
            let transform = props.transform * glyph.transform();
            self.glyphs.push(PlacedGlyph::new(text, transform, advance.unwrap_or(500.0).into()));
        }
    }

    fn draw_image(&mut self, image: Image<'a, '_>, props: ImageDrawProps<'a>) {
        let pixels = KurboRect::new(0.0, 0.0, image.width().into(), image.height().into());
        self.images.push(rect(props.transform.transform_rect_bbox(pixels)));
    }

    fn draw_path(&mut self, _: &BezPath, _: DrawProps<'a>, _: &DrawMode) {}
    fn push_clip_path(&mut self, _: &ClipPath) {}
    fn push_transparency_group(&mut self, _: f32, _: Option<SoftMask<'a>>, _: BlendMode, _: bool, _: bool) {}
    fn pop_clip(&mut self) {}
    fn pop_transparency_group(&mut self) {}
}

impl PlacedGlyph {
    /// Glyphs are drawn in a space of 1000 units per em. The box spans a typical
    /// ascender and descender, so a whole line gets one even height.
    fn new(text: String, transform: Affine, advance: f64) -> Self {
        let origin = transform * KurboPoint::ORIGIN;
        let up = transform * KurboPoint::new(0.0, 1000.0);
        let bounds = transform.transform_rect_bbox(KurboRect::new(0.0, -220.0, advance, 800.0));
        Self { text, origin: Point { x: origin.x, y: origin.y }, bounds: rect(bounds), size: (up - origin).hypot() }
    }
}

fn unicode(text: hayro::hayro_interpret::hayro_cmap::BfString) -> String {
    use hayro::hayro_interpret::hayro_cmap::BfString;
    let text = match text {
        BfString::Char(char) => char.to_string(),
        BfString::String(text) => text,
    };
    // Typographic ligatures look right on the page but would break search and copying.
    text.chars()
        .map(|char| match char {
            'ﬀ' => "ff".to_owned(),
            'ﬁ' => "fi".to_owned(),
            'ﬂ' => "fl".to_owned(),
            'ﬃ' => "ffi".to_owned(),
            'ﬄ' => "ffl".to_owned(),
            '\u{00AD}' => "-".to_owned(),
            char if char.is_control() => String::new(),
            char => char.to_string(),
        })
        .collect()
}

fn rect(r: KurboRect) -> Rect {
    Rect { x: r.x0, y: r.y0, width: r.width(), height: r.height() }
}
