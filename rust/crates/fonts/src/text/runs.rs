//! Parts of a text that one font can set in one go.

use super::{Glyph, Run};
use crate::{Font, Library, Standard};
use std::ops::Range;
use unicode_bidi::Level;

/// Text in one font, one script and one direction.
pub struct Piece {
    font: Font,
    range: Range<usize>,
    is_backwards: bool,
}

/// The smallest part of a text that cannot be taken apart, with its width in points.
#[derive(Clone, Debug, PartialEq)]
pub struct Cluster {
    pub range: Range<usize>,
    pub width: f64,
}

/// In the order of reading. `levels` tells the direction of each byte.
pub fn split(library: &Library, main: &Font, text: &str, range: Range<usize>, levels: &[Level]) -> Vec<Piece> {
    let mut pieces: Vec<Piece> = Vec::new();
    let mut script = None;
    for (index, char) in text[range.clone()].char_indices() {
        let start = range.start + index;
        let end = start + char.len_utf8();
        let is_backwards = levels[start].is_rtl();
        let next_script = script_of(char).or(script);
        let has_other_script = script.is_some() && next_script != script;
        script = next_script;
        if let Some(last) = pieces.last_mut()
            && last.is_backwards == is_backwards
            && !has_other_script
            && (belongs_to_the_one_before(char) || is_same(&last.font, &font_for(library, main, char)))
        {
            last.range.end = end;
            continue;
        }
        pieces.push(Piece { font: font_for(library, main, char), range: start..end, is_backwards });
    }
    pieces
}

/// Marks above and below letters, and what joins emoji.
fn belongs_to_the_one_before(char: char) -> bool {
    matches!(char, '\u{300}'..='\u{36F}' | '\u{200C}' | '\u{200D}' | '\u{20D0}'..='\u{20FF}' | '\u{FE00}'..='\u{FE0F}')
}

fn font_for(library: &Library, main: &Font, char: char) -> Font {
    let is_there = match main {
        Font::Standard(_) => Standard::encode(char).is_some(),
        Font::Installed(face) => face.has(char) || char.is_whitespace(),
    };
    if is_there || char.is_control() {
        return main.clone();
    }
    let is_bold = match main {
        Font::Standard(font) => font.is_bold(),
        Font::Installed(face) => face.name.contains("Bold"),
    };
    library.with_letter(char, is_bold).map_or_else(|| main.clone(), Font::Installed)
}

fn is_same(a: &Font, b: &Font) -> bool {
    match (a, b) {
        (Font::Standard(a), Font::Standard(b)) => a == b,
        (Font::Installed(a), Font::Installed(b)) => a.name == b.name,
        _ => false,
    }
}

/// Which script a letter is from, roughly. Digits and punctuation go with any.
fn script_of(char: char) -> Option<u32> {
    match char as u32 {
        code @ (0x41..=0x5A | 0x61..=0x7A | 0xAA..=0x24F | 0x1E00..=0x1EFF) if char.is_alphabetic() || code < 0x80 => {
            Some(0)
        }
        0x370..=0x3FF | 0x1F00..=0x1FFF => Some(1),
        0x400..=0x52F => Some(2),
        0x600..=0x6FF | 0x750..=0x77F | 0x8A0..=0x8FF | 0xFB50..=0xFDFF | 0xFE70..=0xFEFE => Some(3),
        0x2E80..=0x9FFF | 0xF900..=0xFAFF | 0x20000..=0x3FFFF => Some(4),
        code @ 0x530..=0x1DFF => Some(100 + code / 0x80),
        0xAC00..=0xD7AF => Some(5),
        _ => None,
    }
}

impl Piece {
    /// Turns it into glyphs, from left to right.
    pub fn set(&self, text: &str, size: f64) -> Run {
        let part = &text[self.range.clone()];
        let glyphs = match &self.font {
            Font::Standard(font) => part
                .chars()
                .map(|char| Glyph {
                    id: Standard::encode(char).unwrap_or(b'?').into(),
                    advance: f64::from(font.advance(char)) * size / 1000.0,
                    offset: (0.0, 0.0),
                    text: char.into(),
                })
                .collect(),
            Font::Installed(face) => {
                let scale = size / face.units_per_em();
                let mut told = None;
                let glyph = |shaped: crate::face::Shaped| {
                    let is_first = told.replace(shaped.text.start) != Some(shaped.text.start);
                    Glyph {
                        id: shaped.id,
                        advance: shaped.advance * scale,
                        offset: (shaped.dx * scale, shaped.dy * scale),
                        text: if is_first { part[shaped.text].to_owned() } else { String::new() },
                    }
                };
                face.shape(part, self.is_backwards).into_iter().map(glyph).collect()
            }
        };
        Run { font: self.font.clone(), glyphs }
    }
}

/// How wide each smallest part of the text is, in the order of reading.
pub fn clusters(pieces: &[Piece], text: &str, size: f64) -> Vec<Cluster> {
    let mut clusters = Vec::new();
    for piece in pieces {
        match &piece.font {
            Font::Standard(font) => {
                clusters.extend(text[piece.range.clone()].char_indices().map(|(index, char)| {
                    let start = piece.range.start + index;
                    let width = f64::from(font.advance(char)) * size / 1000.0;
                    Cluster { range: start..start + char.len_utf8(), width }
                }));
            }
            Font::Installed(face) => {
                let scale = size / face.units_per_em();
                let mut shaped = face.shape(&text[piece.range.clone()], piece.is_backwards);
                shaped.sort_by_key(|glyph| glyph.text.start);
                for glyph in shaped {
                    let range = piece.range.start + glyph.text.start..piece.range.start + glyph.text.end;
                    match clusters.last_mut() {
                        Some(last) if last.range == range => last.width += glyph.advance * scale,
                        _ => clusters.push(Cluster { range, width: glyph.advance * scale }),
                    }
                }
            }
        }
    }
    clusters
}
