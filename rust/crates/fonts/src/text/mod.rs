//! Breaks text into lines, as browsers do it, so that the editor and the page agree.

mod breaking;
mod runs;

use crate::{Font, Library};
use unicode_bidi::BidiInfo;

/// Lengths are in points.
pub struct Layout {
    pub lines: Vec<Line>,
    /// Distance between two baselines.
    pub line_height: f64,
    /// From the top of a line to its baseline.
    pub ascent: f64,
}

pub struct Line {
    /// Without the spaces at its end.
    pub width: f64,
    /// From left to right.
    pub runs: Vec<Run>,
    pub is_backwards: bool,
    /// Whether the paragraph goes on in the next line.
    pub continues: bool,
}

/// Neighbouring glyphs of the same font.
pub struct Run {
    pub font: Font,
    pub glyphs: Vec<Glyph>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Glyph {
    /// In a standard font, the byte in the Windows encoding.
    pub id: u32,
    pub advance: f64,
    /// How far it is moved from its place, upwards and to the right.
    pub offset: (f64, f64),
    /// What it stands for. Only the first of several glyphs has it.
    pub text: String,
}

impl Layout {
    pub fn height(&self) -> f64 {
        self.lines.len() as f64 * self.line_height
    }
}

/// Sets `text` in a column of a given width. `font` is a PostScript name and `size` in points.
pub fn lay_out(library: &Library, font: &str, size: f64, text: &str, width: f64) -> Layout {
    let font = library.find(font);
    let height = match &font {
        Font::Standard(font) => font.height(),
        Font::Installed(face) => face.height(),
    };
    let text = text.replace("\r\n", "\n").replace(['\r', '\u{2028}'], "\n").replace('\t', "    ");
    let lines =
        text.split('\n').flat_map(|paragraph| paragraph_lines(library, &font, size, paragraph, width)).collect();
    Layout { lines, line_height: height.line() * size, ascent: (height.ascent + height.leading / 2.0) * size }
}

fn paragraph_lines(library: &Library, font: &Font, size: f64, text: &str, width: f64) -> Vec<Line> {
    let bidi = BidiInfo::new(text, None);
    let Some(paragraph) = bidi.paragraphs.first() else {
        return vec![Line { width: 0.0, runs: Vec::new(), is_backwards: false, continues: false }];
    };
    let is_backwards = paragraph.level.is_rtl();
    let pieces = runs::split(library, font, text, 0..text.len(), &bidi.levels);
    let clusters = runs::clusters(&pieces, text, size);
    let ranges = breaking::lines(text, &clusters, width);
    let count = ranges.len();
    let line = |(index, range): (usize, std::ops::Range<usize>)| {
        // Spaces at the end of a line hang over its edge.
        let end = range.start + text[range.clone()].trim_end().len();
        let visible = range.start..end;
        let (levels, order) = bidi.visual_runs(paragraph, visible.clone());
        let runs: Vec<Run> = order
            .into_iter()
            .filter(|part| !part.is_empty() && !visible.is_empty())
            .flat_map(|part| {
                let is_backwards = levels[part.start].is_rtl();
                let mut pieces = runs::split(library, font, text, part, &levels);
                if is_backwards {
                    pieces.reverse();
                }
                pieces.into_iter().map(|piece| piece.set(text, size)).collect::<Vec<_>>()
            })
            .collect();
        let width = runs.iter().flat_map(|run| &run.glyphs).map(|glyph| glyph.advance).sum();
        Line { width, runs, is_backwards, continues: index + 1 < count }
    };
    ranges.into_iter().enumerate().map(line).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn library() -> Library {
        Library::of_files(&[])
    }

    fn words(layout: &Layout) -> Vec<String> {
        let line =
            |line: &Line| line.runs.iter().flat_map(|run| &run.glyphs).map(|glyph| glyph.text.as_str()).collect();
        layout.lines.iter().map(line).collect()
    }

    #[test]
    fn wraps_at_words_and_keeps_paragraphs() {
        // "aaaa" is 22.24 points wide at size 10, so two fit on a line with their space.
        let layout = lay_out(&library(), "Helvetica", 10.0, "aaaa aaaa aaaa\n\nb", 50.0);
        assert_eq!(words(&layout), ["aaaa aaaa", "aaaa", "", "b"]);
        assert_eq!(layout.lines.iter().map(|line| line.continues).collect::<Vec<_>>(), [true, false, false, false]);
        assert!((layout.lines[1].width - 22.24).abs() < 1e-9);
        assert!((layout.line_height - 11.5).abs() < 1e-9);
    }

    #[test]
    fn breaks_words_that_never_fit() {
        let layout = lay_out(&library(), "Helvetica", 10.0, "aaaaaa", 12.0);
        assert_eq!(words(&layout), ["aa", "aa", "aa"]);
        assert_eq!(words(&lay_out(&library(), "Helvetica", 10.0, "aaa", 1.0)), ["a", "a", "a"]);
    }

    #[test]
    fn letters_that_no_font_has_leave_a_mark() {
        let layout = lay_out(&library(), "Helvetica", 10.0, "aж", 100.0);
        assert_eq!(layout.lines[0].runs.last().unwrap().glyphs[0].id, u32::from(b'?'));
        assert_eq!(words(&layout), ["aж"]);
    }

    /// Only where the computer has fonts for them.
    #[test]
    fn other_scripts_get_a_font_of_their_own() {
        let library = Library::installed();
        if library.with_letter('ж', false).is_some() {
            let layout = lay_out(library, "Helvetica", 10.0, "abc жук", 100.0);
            assert!(layout.lines[0].runs.iter().any(|run| matches!(run.font, Font::Installed(_))));
            assert_eq!(words(&layout), ["abc жук"]);
        }
        if library.with_letter('س', false).is_some() {
            let layout = lay_out(library, "Helvetica", 10.0, "سلام abc", 100.0);
            let line = &layout.lines[0];
            assert!(line.is_backwards);
            // The words after the Arabic one stand to its left, and each reads in its own direction.
            assert!(words(&layout)[0].starts_with("abc"), "{:?}", words(&layout));
            assert!(line.runs.last().unwrap().glyphs.last().unwrap().text.starts_with('س'));
        }
    }
}
