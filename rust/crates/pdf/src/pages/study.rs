//! Blank, ruled and squared pages for notes between slides.

use lopdf::{Document, ObjectId, Stream, dictionary};
use model::pdf::{PageSize, PageStyle};
use std::fmt::Write;

pub const A4: PageSize = PageSize { width: 595.0, height: 842.0 };

/// Adds a page to the document's objects. The caller puts it in the page tree.
pub fn page(document: &mut Document, size: PageSize, style: PageStyle) -> ObjectId {
    let content = document.add_object(Stream::new(dictionary! {}, content(size, style).into_bytes()));
    document.add_object(dictionary! {
        "Type" => "Page",
        "MediaBox" => vec![0.into(), 0.into(), (size.width as f32).into(), (size.height as f32).into()],
        "Resources" => dictionary! {},
        "Contents" => content,
    })
}

fn content(PageSize { width, height }: PageSize, style: PageStyle) -> String {
    // A warm paper white, easier on the eyes than pure white.
    let mut out = format!("0.99 0.988 0.975 rg 0 0 {width} {height} re f\n");
    let mut line = |x1: f64, y1: f64, x2: f64, y2: f64| {
        let _ = writeln!(out, "{x1:.1} {y1:.1} m {x2:.1} {y2:.1} l S");
    };
    match style {
        PageStyle::Blank => {}
        PageStyle::Ruled => {
            for y in steps(44.0, height - 64.0, 26.0) {
                line(44.0, y, width - 44.0, y);
            }
            line(72.0, 36.0, 72.0, height - 36.0);
        }
        PageStyle::Grid => {
            for x in steps(36.0, width - 36.0, 22.0) {
                line(x, 36.0, x, height - 36.0);
            }
            for y in steps(36.0, height - 36.0, 22.0) {
                line(36.0, y, width - 36.0, y);
            }
        }
    }
    out.replacen('\n', "\n0.83 0.86 0.89 RG 0.6 w\n", 1)
}

fn steps(from: f64, to: f64, by: f64) -> impl Iterator<Item = f64> {
    (0..).map(move |step| from + f64::from(step) * by).take_while(move |at| *at <= to)
}
