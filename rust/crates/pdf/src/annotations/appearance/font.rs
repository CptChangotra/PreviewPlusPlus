//! The fonts of a text box as objects of a PDF.

use super::canvas::Canvas;
use crate::space::{real, reals};
use fonts::{Face, Font, Layout, Standard, subset};
use lopdf::{Document, Object, Stream, dictionary};
use std::{collections::BTreeMap, fmt::Write, sync::Arc};

/// Every font in use, under the names F0, F1 and so on.
pub struct FontList(Vec<Entry>);

enum Entry {
    Standard(Standard),
    Embedded { face: Arc<Face>, glyphs: Codes },
}

/// Which number each glyph gets in the small font that goes into the PDF.
pub struct Codes {
    /// The numbers in the font of the computer. The first one stands for unknown letters.
    glyphs: Vec<u32>,
    numbers: BTreeMap<u32, u16>,
    texts: BTreeMap<u16, String>,
    is_standard: bool,
}

impl Codes {
    fn new(is_standard: bool) -> Self {
        Self { glyphs: vec![0], numbers: BTreeMap::from([(0, 0)]), texts: BTreeMap::new(), is_standard }
    }

    fn add(&mut self, glyph: u32, text: &str) {
        let next = self.glyphs.len() as u16;
        let number = *self.numbers.entry(glyph).or_insert(next);
        if number == next {
            self.glyphs.push(glyph);
        }
        if !text.is_empty() {
            self.texts.entry(number).or_insert_with(|| text.to_owned());
        }
    }

    /// How a glyph is written in a string.
    pub fn of(&self, glyph: u32) -> String {
        if self.is_standard {
            return format!("{glyph:02X}");
        }
        format!("{:04X}", self.numbers.get(&glyph).copied().unwrap_or_default())
    }
}

const STANDARD: Codes =
    Codes { glyphs: Vec::new(), numbers: BTreeMap::new(), texts: BTreeMap::new(), is_standard: true };

impl FontList {
    pub fn of(layout: &Layout) -> Self {
        let mut list = Self(Vec::new());
        for run in layout.lines.iter().flat_map(|line| &line.runs) {
            let index = list.index_of(&run.font);
            if let Entry::Embedded { glyphs, .. } = &mut list.0[index] {
                run.glyphs.iter().for_each(|glyph| glyphs.add(glyph.id, &glyph.text));
            }
        }
        list
    }

    fn index_of(&mut self, font: &Font) -> usize {
        let known = self.0.iter().position(|entry| match (entry, font) {
            (Entry::Standard(known), Font::Standard(font)) => known == font,
            (Entry::Embedded { face: known, .. }, Font::Installed(face)) => known.name == face.name,
            _ => false,
        });
        known.unwrap_or_else(|| {
            self.0.push(match font {
                Font::Standard(font) => Entry::Standard(*font),
                Font::Installed(face) => Entry::Embedded { face: face.clone(), glyphs: Codes::new(false) },
            });
            self.0.len() - 1
        })
    }

    pub fn codes(&mut self, font: &Font) -> (String, &Codes) {
        let index = self.index_of(font);
        let codes = match &self.0[index] {
            Entry::Standard(_) => const { &STANDARD },
            Entry::Embedded { glyphs, .. } => glyphs,
        };
        (format!("F{index}"), codes)
    }

    pub fn embed(self, document: &mut Document, canvas: &mut Canvas) {
        for (index, entry) in self.0.into_iter().enumerate() {
            let font = match entry {
                Entry::Standard(font) => dictionary! {
                    "Type" => "Font",
                    "Subtype" => "Type1",
                    "BaseFont" => font.name(),
                    "Encoding" => "WinAnsiEncoding",
                }
                .into(),
                Entry::Embedded { face, glyphs } => embedded(document, &face, &glyphs),
            };
            canvas.register("Font", &format!("F{index}"), font);
        }
    }
}

fn embedded(document: &mut Document, face: &Face, codes: &Codes) -> Object {
    let subset = subset(face, &codes.glyphs);
    // Six letters in front say that it is only a part of the font.
    let name = format!("PREVPP+{}", face.name.replace(|char: char| !char.is_ascii_alphanumeric() && char != '-', ""));
    let height = face.height();
    let length = subset.bytes.len() as i64;
    let file = document.add_object(Stream::new(dictionary! { "Length1" => length }, subset.bytes));
    let descriptor = document.add_object(dictionary! {
        "Type" => "FontDescriptor",
        "FontName" => name.as_str(),
        "Flags" => 4,
        "FontBBox" => reals(subset.bounds),
        "ItalicAngle" => 0,
        "Ascent" => real(height.ascent * 1000.0),
        "Descent" => real(-height.descent * 1000.0),
        "CapHeight" => real(height.ascent * 1000.0),
        "StemV" => 80,
        "FontFile2" => file,
    });
    let descendant = document.add_object(dictionary! {
        "Type" => "Font",
        "Subtype" => "CIDFontType2",
        "BaseFont" => name.as_str(),
        "CIDSystemInfo" => dictionary! {
            "Registry" => Object::string_literal("Adobe"),
            "Ordering" => Object::string_literal("Identity"),
            "Supplement" => 0,
        },
        "FontDescriptor" => descriptor,
        "W" => vec![0.into(), reals(subset.widths)],
        "CIDToGIDMap" => "Identity",
    });
    let meaning = document.add_object(Stream::new(dictionary! {}, meaning(codes).into_bytes()));
    let font = dictionary! {
        "Type" => "Font",
        "Subtype" => "Type0",
        "BaseFont" => name.as_str(),
        "Encoding" => "Identity-H",
        "DescendantFonts" => vec![descendant.into()],
        "ToUnicode" => meaning,
    };
    document.add_object(font).into()
}

/// Which letters the glyphs stand for, so that the text can be searched and copied.
fn meaning(codes: &Codes) -> String {
    /// The format allows no more in one block.
    const BLOCK: usize = 100;
    let mut out = String::from(
        "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n\
         /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n\
         /CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n\
         1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n",
    );
    let entries: Vec<_> = codes.texts.iter().collect();
    for block in entries.chunks(BLOCK) {
        let _ = writeln!(out, "{} beginbfchar", block.len());
        for (number, text) in block {
            let text: String = text.encode_utf16().map(|unit| format!("{unit:04X}")).collect();
            let _ = writeln!(out, "<{number:04X}> <{text}>");
        }
        out.push_str("endbfchar\n");
    }
    out.push_str("endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n");
    out
}
