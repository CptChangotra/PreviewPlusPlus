//! How a text box looks, in the entries that PDFs have for it.

use super::{all_numbers, numbers};
use crate::space::{real, reals};
use fonts::Standard;
use lopdf::{Dictionary, Document, Object, dictionary};
use model::pdf::{Rgba, TextAlign, TextBoxStyle};

/// PDFs know no colour for the frame of a text box.
const BORDER_COLOR: &[u8] = b"PPPBorderColor";

pub fn write(dict: &mut Dictionary, style: &TextBoxStyle) {
    let Rgba { r, g, b, .. } = style.color;
    dict.set("DA", Object::string_literal(format!("/{} {} Tf {r:.4} {g:.4} {b:.4} rg", style.font, style.size)));
    dict.set("Q", TextAlign::ALL.iter().position(|align| *align == style.align).unwrap_or_default() as i64);
    dict.remove(b"C");
    if let Some(fill) = style.fill {
        dict.set("C", color(fill));
        dict.set("IC", color(fill));
    }
    let mut border = dictionary! { "Type" => "Border", "W" => real(style.border), "S" => "S" };
    if let Some((dash, gap)) = style.dash() {
        border.set("S", "D");
        border.set("D", reals([dash, gap]));
    }
    dict.set("BS", border);
    if style.border > 0.0 {
        dict.set(BORDER_COLOR, color(style.border_color));
    }
}

fn color(Rgba { r, g, b, .. }: Rgba) -> Object {
    reals([r, g, b])
}

pub fn read(document: &Document, dict: &Dictionary) -> TextBoxStyle {
    let (font, size, color) = default_appearance(document, dict);
    let (background, inside) = (read_color(document, dict, b"C"), read_color(document, dict, b"IC"));
    // Some programs keep the colour of the frame in the first one.
    let stray = background.filter(|background| inside.is_some_and(|inside| !inside.is_like(*background, 0.001)));
    let (border, is_dashed) = border(document, dict);
    let align = dict.get_deref(b"Q", document).and_then(Object::as_i64).unwrap_or_default();
    TextBoxStyle {
        font,
        size,
        color,
        fill: inside.or(background),
        border,
        is_dashed: is_dashed && border > 0.0,
        border_color: read_color(document, dict, BORDER_COLOR).or(stray).unwrap_or(color),
        align: usize::try_from(align).ok().and_then(|align| TextAlign::ALL.get(align).copied()).unwrap_or_default(),
    }
}

fn read_color(document: &Document, dict: &Dictionary, key: &[u8]) -> Option<Rgba> {
    match *all_numbers(document, dict, key)?.as_slice() {
        [gray] => Some(Rgba::rgb(gray, gray, gray)),
        [r, g, b] => Some(Rgba::rgb(r, g, b)),
        [c, m, y, k] => Some(Rgba::rgb((1.0 - c) * (1.0 - k), (1.0 - m) * (1.0 - k), (1.0 - y) * (1.0 - k))),
        _ => None,
    }
}

fn border(document: &Document, dict: &Dictionary) -> (f64, bool) {
    if let Ok(style) = dict.get_deref(b"BS", document).and_then(Object::as_dict) {
        let width = style.get_deref(b"W", document).and_then(Object::as_float).map_or(1.0, f64::from);
        let is_dashed = style.get_deref(b"S", document).and_then(Object::as_name).is_ok_and(|kind| kind == b"D");
        return (width, is_dashed);
    }
    (numbers::<3>(document, dict, b"Border").map_or(0.0, |[_, _, width]| width), false)
}

/// Font, size and colour of the words, from a string such as `/Helvetica 12 Tf 0 0 0 rg`.
fn default_appearance(document: &Document, dict: &Dictionary) -> (String, f64, Rgba) {
    let raw = dict.get_deref(b"DA", document).ok().and_then(|da| da.as_str().ok()).unwrap_or_default();
    let raw = String::from_utf8_lossy(raw);
    let parts: Vec<&str> = raw.split_whitespace().collect();
    // The `count` numbers in front of an operator.
    let before = |operator: &str, count: usize| -> Option<Vec<f64>> {
        let at = parts.iter().position(|part| *part == operator)?;
        parts[at.checked_sub(count)?..at].iter().map(|part| part.parse().ok()).collect()
    };
    let font = parts.iter().copied().find_map(|part| part.strip_prefix('/')).unwrap_or("Helvetica");
    let font = Standard::named(font).map_or_else(|| font.to_owned(), |font| font.name().to_owned());
    let size = before("Tf", 1).map(|size| size[0]).filter(|size| *size > 0.0).unwrap_or(12.0);
    let color = match (before("rg", 3).as_deref(), before("g", 1).as_deref()) {
        (Some(&[r, g, b]), _) => Rgba::rgb(r, g, b),
        (_, Some(&[gray])) => Rgba::rgb(gray, gray, gray),
        _ => Rgba::BLACK,
    };
    (font, size, color)
}
