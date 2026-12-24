//! Quotes that remember where they come from (Swift: WorkspaceSessionController+Sources.swift).

use crate::{file::file_name, search::Place};

impl Place {
    /// The end of a link that leads there: "page=3". Counted from one, like everything people read.
    pub fn anchor(self) -> String {
        match self {
            Self::Page(n) => format!("page={}", n + 1),
            Self::Chapter(n) => format!("chapter={}", n + 1),
            Self::Line(n) => format!("line={}", n + 1),
        }
    }

    /// Other parameters may stand next to it, as in "page=3&height=500".
    pub fn from_anchor(anchor: &str) -> Option<Self> {
        anchor.split('&').find_map(Self::from_parameter)
    }

    fn from_parameter(parameter: &str) -> Option<Self> {
        let (key, number) = parameter.split_once('=')?;
        let index = number.parse::<usize>().ok()?.checked_sub(1)?;
        match key {
            "page" => Some(Self::Page(index)),
            "chapter" => Some(Self::Chapter(index)),
            "line" => Some(Self::Line(index)),
            _ => None,
        }
    }
}

/// `text` as a quote in Markdown, with a link back to its source below.
pub fn quote(text: &str, path: &str, place: Option<Place>) -> String {
    let citation = citation(path, place);
    let text = text.trim();
    if text.is_empty() {
        return citation;
    }
    format!("> {}\n\n{citation}", text.lines().collect::<Vec<_>>().join("\n> "))
}

fn citation(path: &str, place: Option<Place>) -> String {
    let name = file_name(path).replace('[', "(").replace(']', ")");
    let (label, anchor) = match place {
        None => (String::new(), String::new()),
        Some(place) => {
            let label = match place {
                Place::Page(n) => format!(" · p. {}", n + 1),
                Place::Chapter(n) => format!(" · ch. {}", n + 1),
                Place::Line(n) => format!(" · line {}", n + 1),
            };
            (label, format!("#{}", place.anchor()))
        }
    };
    format!("[{name}{label}](/{}{anchor})", encode(path))
}

/// Everything a Markdown link could trip over becomes `%XX`.
fn encode(path: &str) -> String {
    let mut encoded = String::with_capacity(path.len());
    for byte in path.bytes() {
        if byte.is_ascii_alphanumeric() || b"/-._~".contains(&byte) {
            encoded.push(byte.into());
        } else {
            encoded.push_str(&format!("%{byte:02X}"));
        }
    }
    encoded
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quotes_lead_back_to_their_source() {
        assert_eq!(
            quote("Two\nlines \n", "Week 1/Rings [a].pdf", Some(Place::Page(0))),
            "> Two\n> lines\n\n[Rings (a).pdf · p. 1](/Week%201/Rings%20%5Ba%5D.pdf#page=1)"
        );
        assert_eq!(quote("", "a.md", None), "[a.md](/a.md)");
    }

    #[test]
    fn anchors_go_both_ways() {
        for place in [Place::Page(2), Place::Chapter(0), Place::Line(7)] {
            assert_eq!(Place::from_anchor(&place.anchor()), Some(place));
        }
        assert_eq!(Place::from_anchor("page=0"), None);
        assert_eq!(Place::from_anchor("introduction"), None);
    }
}
