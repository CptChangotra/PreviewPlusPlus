//! PDFs shown within a note: `![[slides.pdf#page=3&height=500]]`.
//!
//! Swift: MarkdownPDFEmbed in EmbeddedPDF.swift

use std::ops::RangeInclusive;

const USUAL_HEIGHT: u32 = 400;
/// The least and the most pixels.
pub const EMBED_HEIGHTS: RangeInclusive<u32> = 120..=1200;

/// What the part behind the `#` asks for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PdfEmbed {
    /// The page it begins with, counted from zero.
    pub page: usize,
    pub height: u32,
}

impl PdfEmbed {
    pub fn of(anchor: Option<&str>) -> Self {
        let parameter = |name: &str| {
            let mut parts = anchor.unwrap_or_default().split('&').filter_map(|part| part.split_once('='));
            parts.find_map(|(key, value)| if key == name { value.parse::<u32>().ok() } else { None })
        };
        Self {
            page: parameter("page").unwrap_or(1).saturating_sub(1) as usize,
            height: fitting(parameter("height").unwrap_or(USUAL_HEIGHT)),
        }
    }

    /// The source of an embedded PDF, now with this height.
    pub fn resized(source: &str, height: u32) -> String {
        let height = fitting(height);
        let known = source.match_indices("height=").find(|(at, _)| source[..*at].ends_with(['#', '&']));
        if let Some((at, name)) = known {
            let value = at + name.len();
            let rest = source[value..].find(['&', '|', ']', '>', ')']).map_or(source.len(), |length| value + length);
            return format!("{}{height}{}", &source[..value], &source[rest..]);
        }
        let end = end_of_target(source);
        let sign = if source[..end].contains('#') { '&' } else { '#' };
        format!("{}{sign}height={height}{}", &source[..end], &source[end..])
    }
}

fn fitting(height: u32) -> u32 {
    height.clamp(*EMBED_HEIGHTS.start(), *EMBED_HEIGHTS.end())
}

/// Where the name of the file ends, with everything that belongs to it.
fn end_of_target(source: &str) -> usize {
    let (start, ends): (usize, &[char]) = if source.starts_with("![[") {
        (3, &['|', ']'])
    } else {
        match source.find("](<") {
            Some(bracket) => (bracket + 3, &['>']),
            None => (source.find("](").map_or(0, |bracket| bracket + 2), &[')', ' ']),
        }
    };
    source[start..].find(ends).map_or(source.len(), |length| start + length)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_page_and_height() {
        let read = |anchor| {
            let PdfEmbed { page, height } = PdfEmbed::of(anchor);
            (page, height)
        };
        assert_eq!(read(None), (0, 400));
        assert_eq!(read(Some("page=3&height=500")), (2, 500));
        assert_eq!(read(Some("height=9000&page=0")), (0, 1200));
        assert_eq!(read(Some("Heading")), (0, 400));
    }

    #[test]
    fn writes_the_height_where_it_belongs() {
        let resized = |source| PdfEmbed::resized(source, 300);
        assert_eq!(resized("![[a.pdf]]"), "![[a.pdf#height=300]]");
        assert_eq!(resized("![[a.pdf#page=2]]"), "![[a.pdf#page=2&height=300]]");
        assert_eq!(resized("![[a.pdf#page=2|500]]"), "![[a.pdf#page=2&height=300|500]]");
        assert_eq!(resized("![[a.pdf#height=120&page=2]]"), "![[a.pdf#height=300&page=2]]");
        assert_eq!(resized("![text](a.pdf)"), "![text](a.pdf#height=300)");
        assert_eq!(resized("![text](a.pdf \"title\")"), "![text](a.pdf#height=300 \"title\")");
        assert_eq!(resized("![text](<my a.pdf#page=1>)"), "![text](<my a.pdf#page=1&height=300>)");
        assert_eq!(PdfEmbed::resized("![[a.pdf]]", 5), "![[a.pdf#height=120]]");
    }
}
