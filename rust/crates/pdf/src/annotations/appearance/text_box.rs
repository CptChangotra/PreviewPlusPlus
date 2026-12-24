//! Text boxes: the background, the frame and the words.

use super::{canvas::Canvas, font::FontList};
use fonts::{Layout, Library, Line, lay_out};
use lopdf::Document;
use model::pdf::{Rect, TEXT_BOX_INSET, TextAlign, TextBoxStyle};
use std::fmt::Write;

/// How high a box must be for its words.
pub fn height(text: &str, width: f64, style: &TextBoxStyle) -> f64 {
    set(text, width, style).height().ceil() + 2.0 * TEXT_BOX_INSET.1
}

fn set(text: &str, width: f64, style: &TextBoxStyle) -> Layout {
    let room = (width - 2.0 * TEXT_BOX_INSET.0).max(1.0);
    lay_out(Library::installed(), &style.font, style.size, text, room)
}

pub fn draw(document: &mut Document, canvas: &mut Canvas, rect: Rect, text: &str, style: &TextBoxStyle) {
    if let Some(fill) = style.fill {
        canvas.fill_with(fill);
        canvas.rectangle(rect, "f");
    }
    if style.border > 0.0 {
        canvas.stroke_with(style.border_color);
        canvas.op(&format!("{:.2} w 0 J 0 j", style.border));
        if let Some((dash, gap)) = style.dash() {
            canvas.op(&format!("[{dash} {gap}] 0 d"));
        }
        canvas.rectangle(rect.expanded(-style.border / 2.0), "S");
    }
    words(document, canvas, rect, &set(text, rect.width, style), style);
}

fn words(document: &mut Document, canvas: &mut Canvas, rect: Rect, layout: &Layout, style: &TextBoxStyle) {
    canvas.fill_with(style.color);
    let mut fonts = FontList::of(layout);
    let mut operators = String::from("BT\n");
    let room = rect.width - 2.0 * TEXT_BOX_INSET.0;
    for (index, line) in layout.lines.iter().enumerate() {
        let baseline = rect.y + TEXT_BOX_INSET.1 + index as f64 * layout.line_height + layout.ascent;
        let rest = room - line.width;
        let left = match style.align {
            TextAlign::Left => 0.0,
            TextAlign::Justified if !line.is_backwards => 0.0,
            TextAlign::Center => rest / 2.0,
            TextAlign::Right | TextAlign::Justified => rest,
        };
        let stretch = if style.align == TextAlign::Justified && line.continues { stretch(line, rest) } else { 0.0 };
        let left = if stretch > 0.0 { 0.0 } else { left };
        let mut x = rect.x + TEXT_BOX_INSET.0 + left;
        for run in &line.runs {
            let (name, codes) = fonts.codes(&run.font);
            let _ = writeln!(operators, "/{name} {:.2} Tf", style.size);
            // Glyphs are placed one by one. That is the only way to get every offset right in all viewers.
            for glyph in &run.glyphs {
                // Page space runs downwards, so letters are flipped back upright.
                let (dx, dy) = glyph.offset;
                let _ =
                    writeln!(operators, "1 0 0 -1 {:.3} {:.3} Tm <{}> Tj", x + dx, baseline - dy, codes.of(glyph.id));
                x += glyph.advance + if glyph.text == " " { stretch } else { 0.0 };
            }
        }
    }
    operators.push_str("ET");
    canvas.op(&operators);
    fonts.embed(document, canvas);
}

/// How much wider each space gets, so that the line fills the box.
fn stretch(line: &Line, rest: f64) -> f64 {
    let spaces = line.runs.iter().flat_map(|run| &run.glyphs).filter(|glyph| glyph.text == " ").count();
    if spaces == 0 { 0.0 } else { rest.max(0.0) / spaces as f64 }
}
