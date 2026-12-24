//! A small TrueType font that has only the glyphs a page uses.
//!
//! The outlines are drawn anew, so this works for every kind of font, also for one style of a variable font.

mod glyph;
mod tables;

pub(crate) use tables::assemble;

use crate::Face;
use tables::Writer;

pub struct Subset {
    /// The bytes of the font.
    pub bytes: Vec<u8>,
    /// Width of each glyph, in thousandths of the font size.
    pub widths: Vec<f64>,
    /// Left, bottom, right and top of everything, in thousandths of the font size.
    pub bounds: [f64; 4],
}

/// The glyph at each position of `glyphs` gets that number. The first one should be 0, the box for unknown letters.
pub fn subset(face: &Face, glyphs: &[u32]) -> Subset {
    let units = face.units_per_em();
    let (mut shapes, mut places, mut metrics) = (Vec::new(), Writer::default(), Writer::default());
    let mut bounds = [i16::MAX, i16::MAX, i16::MIN, i16::MIN];
    let (mut most_points, mut most_contours, mut widest) = (0, 0, 0);
    let mut widths = Vec::new();
    for &id in glyphs {
        places.u32(shapes.len() as u32);
        let glyph = glyph::Glyph::of(&face.outline(id));
        let advance = face.advance(id);
        metrics.u16(advance.round() as u16);
        metrics.i16(glyph.bounds[0]);
        widths.push(advance * 1000.0 / units);
        widest = widest.max(advance.round() as u16);
        most_points = most_points.max(glyph.points);
        most_contours = most_contours.max(glyph.contours);
        if glyph.contours > 0 {
            let [left, bottom, right, top] = glyph.bounds;
            bounds = [bounds[0].min(left), bounds[1].min(bottom), bounds[2].max(right), bounds[3].max(top)];
        }
        shapes.extend(glyph.bytes);
    }
    places.u32(shapes.len() as u32);
    if bounds[0] > bounds[2] {
        bounds = [0; 4];
    }

    let count = glyphs.len() as u16;
    let height = face.height();
    let scaled = |share: f64| (share * units).round() as i16;
    let mut head = Writer::default();
    head.u32(0x0001_0000).u32(0x0001_0000).u32(0).u32(0x5F0F_3CF5).u16(0b11).u16(units as u16);
    head.u32(0).u32(0).u32(0).u32(0);
    // The last ones: style, smallest readable size, direction, long offsets.
    head.i16s(&bounds).i16s(&[0, 8, 2, 1, 0]);

    let mut hhea = Writer::default();
    hhea.u32(0x0001_0000).i16(scaled(height.ascent)).i16(-scaled(height.descent)).i16(scaled(height.leading));
    hhea.u16(widest).i16s(&[0, 0, 0, 1]).i16s(&[0; 7]).u16(count);

    let mut maxp = Writer::default();
    maxp.u32(0x0001_0000).u16(count).u16(most_points).u16(most_contours).i16s(&[0, 0, 2]).i16s(&[0; 8]);

    let tables = vec![
        (*b"glyf", shapes),
        (*b"head", head.0),
        (*b"hhea", hhea.0),
        (*b"hmtx", metrics.0),
        (*b"loca", places.0),
        (*b"maxp", maxp.0),
    ];
    let bounds = bounds.map(|side| f64::from(side) * 1000.0 / units);
    Subset { bytes: assemble([0, 1, 0, 0], tables), widths, bounds }
}
