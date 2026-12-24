//! How rich text looks on the page.
//!
//! Swift: PlainTextEditorView with `usesAdaptiveColorMappingForDarkAppearance`

use crate::state::Fonts;
use highlight::{Mark, escape, escaped};
use live::{Page, Row};
use rtf::{Align, Color, LineHeight, Paragraph, Runs, Shift, Style};
use std::{fmt::Write, ops::Range, sync::Arc};

/// The text on its own, without an editor.
pub fn rich_html(text: &str, runs: &Runs, is_dark: bool, fonts: Fonts) -> String {
    fonts.track_all();
    let page = page(text, runs, &[], is_dark, |style| fonts.rich_css(&style.font, style.bold, style.italic));
    page.rows.into_iter().map(|row| row.html).collect()
}

/// `font` is the style of a font on this computer.
pub fn page(text: &str, runs: &Runs, marks: &[Mark], is_dark: bool, font: impl Fn(&Style) -> String) -> Page {
    let pieces: Vec<(Range<usize>, &Arc<Style>, String)> =
        runs.iter().map(|(range, style)| (range, style, letters(style, is_dark, &font(style)))).collect();
    let mut rows = Vec::new();
    let mut start = 0;
    for (line, words) in text.split('\n').enumerate() {
        let range = start..start + words.len();
        start = range.end + 1;
        let first = pieces.partition_point(|(piece, ..)| piece.end <= range.start);
        // The line break knows how an empty paragraph looks.
        let own = pieces.get(first).or(pieces.last());
        let mut html = String::from("<div class=\"line\" style=\"");
        if let Some((_, style, css)) = own {
            html.push_str(&paragraph(&style.paragraph));
            if words.is_empty() {
                escape(css, &mut html);
            }
        }
        html.push_str("\">");
        for (piece, _, css) in
            pieces[first.min(pieces.len())..].iter().take_while(|(piece, ..)| piece.start < range.end)
        {
            let here = piece.start.max(range.start)..piece.end.min(range.end);
            write_piece(text, here, css, marks, &mut html);
        }
        html.push_str(if words.is_empty() { "<br></div>" } else { "</div>" });
        rows.push(Row { range, line, signs: 0, is_block: false, html });
    }
    Page { rows, missing: Vec::new() }
}

fn write_piece(text: &str, range: Range<usize>, css: &str, marks: &[Mark], html: &mut String) {
    let inside = |place: &usize| range.start < *place && *place < range.end;
    let mut borders: Vec<usize> = marks.iter().flat_map(|(mark, _)| [mark.start, mark.end]).filter(inside).collect();
    borders.extend([range.start, range.end]);
    borders.sort_unstable();
    borders.dedup();
    let css = escaped(css);
    for part in borders.windows(2) {
        let covers = |mark: &Range<usize>| mark.start <= part[0] && part[1] <= mark.end;
        let classes: Vec<&str> = marks.iter().filter(|(mark, _)| covers(mark)).map(|(_, class)| *class).collect();
        let _ = write!(html, "<span class=\"{}\" style=\"{css}\">", classes.join(" "));
        for (index, words) in text[part[0]..part[1]].split('\u{2028}').enumerate() {
            if index > 0 {
                html.push_str("<span class=\"soft-break\">\u{2028}</span>");
            }
            escape(words, html);
        }
        html.push_str("</span>");
    }
}

/// Lengths are in twentieths of a point, and a point is as large as a pixel, as on a Mac.
fn paragraph(paragraph: &Paragraph) -> String {
    let mut css = String::new();
    let align = match paragraph.align {
        Align::Left => "",
        Align::Center => "text-align:center;",
        Align::Right => "text-align:right;",
        Align::Justified => "text-align:justify;",
    };
    css.push_str(align);
    let lengths = [
        ("padding-left", paragraph.left.max(0)),
        ("padding-right", paragraph.right.max(0)),
        ("text-indent", paragraph.first),
        ("margin-top", paragraph.before.max(0)),
        ("margin-bottom", paragraph.after.max(0)),
        ("tab-size", paragraph.tabs.first().map_or(0, |tab| tab - paragraph.left).max(0)),
    ];
    for (name, length) in lengths.into_iter().filter(|(_, length)| *length != 0) {
        let _ = write!(css, "{name}:{}px;", f64::from(length) / 20.0);
    }
    match paragraph.line {
        LineHeight::Normal | LineHeight::AtLeast(_) => {}
        LineHeight::Times(times) => {
            let _ = write!(css, "line-height:{:.3};", 1.2 * f64::from(times) / 240.0);
        }
        LineHeight::Exactly(height) => {
            let _ = write!(css, "line-height:{}px;", f64::from(height) / 20.0);
        }
    }
    css
}

fn letters(style: &Style, is_dark: bool, font: &str) -> String {
    let mut css = font.to_owned();
    let size = f64::from(style.size) / 2.0;
    let size = if style.shift == Shift::None { size } else { size * 0.7 };
    let _ = write!(css, "font-size:{size}px;");
    match style.shift {
        Shift::None => {}
        Shift::Superscript => css.push_str("vertical-align:super;"),
        Shift::Subscript => css.push_str("vertical-align:sub;"),
    }
    let lines = match (style.underline, style.strike) {
        (false, false) => "",
        (true, false) => "text-decoration:underline;",
        (false, true) => "text-decoration:line-through;",
        (true, true) => "text-decoration:underline line-through;",
    };
    css.push_str(lines);
    let shown = |color: Color| if is_dark { on_dark(color) } else { color };
    if let Some(Color(red, green, blue)) = style.color.map(shown) {
        let _ = write!(css, "color:rgb({red},{green},{blue});");
    }
    if let Some(Color(red, green, blue)) = style.background.map(shown) {
        let _ = write!(css, "background-color:rgb({red},{green},{blue});");
    }
    css
}

/// On a dark page black becomes white. The file keeps its colours.
fn on_dark(Color(red, green, blue): Color) -> Color {
    let (most, least) = (red.max(green).max(blue), red.min(green).min(blue));
    // As much lighter as it was darker, and the other way round.
    let shift = 255 - i16::from(most) - i16::from(least);
    let turned = |part: u8| (i16::from(part) + shift).clamp(0, 255) as u8;
    Color(turned(red), turned(green), turned(blue))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn html(source: &str, marks: &[Mark]) -> Vec<String> {
        let document = rtf::read(source).unwrap();
        let page =
            page(&document.text, &document.runs, marks, false, |style| format!("font-family:\"{}\";", style.font));
        page.rows.into_iter().map(|row| row.html).collect()
    }

    #[test]
    fn every_paragraph_is_a_line() {
        let rows = html(r"{\rtf1\ansi\deff0{\fonttbl{\f0 Arial;}}\f0\fs32\qc a<\ul b\par\pard\par c}", &[]);
        assert_eq!(
            rows[0],
            "<div class=\"line\" style=\"text-align:center;\">\
             <span class=\"\" style=\"font-family:&quot;Arial&quot;;font-size:16px;\">a&lt;</span>\
             <span class=\"\" style=\"font-family:&quot;Arial&quot;;font-size:16px;text-decoration:underline;\">b</span></div>"
        );
        assert!(rows[1].ends_with("font-size:16px;text-decoration:underline;\"><br></div>"), "{}", rows[1]);
        assert_eq!(rows.len(), 3);
    }

    #[test]
    fn marks_and_soft_breaks_are_inside() {
        let rows = html(r"{\rtf1\ansi one\line two}", &[(1..2, "match")]);
        assert!(rows[0].contains("<span class=\"match\"") && rows[0].contains(">n</span>"));
        assert!(rows[0].contains("e<span class=\"soft-break\">\u{2028}</span>two"));
    }

    #[test]
    fn colours_turn_around_on_dark_pages() {
        assert_eq!(on_dark(Color(0, 0, 0)), Color(255, 255, 255));
        assert_eq!(on_dark(Color(255, 0, 0)), Color(255, 0, 0));
        assert_eq!(on_dark(Color(0, 0, 100)), Color(155, 155, 255));
        assert_eq!(on_dark(Color(230, 230, 230)), Color(25, 25, 25));
    }
}
