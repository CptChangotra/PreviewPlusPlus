//! What a reader marks in a book (Swift: EPUBAnnotation.swift).

use crate::pdf::InkColor;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarkKind {
    Highlight,
    Underline,
    Strikethrough,
    Note,
}

impl MarkKind {
    pub const fn label(self) -> &'static str {
        match self {
            Self::Highlight => "Highlight",
            Self::Underline => "Underline",
            Self::Strikethrough => "Strikethrough",
            Self::Note => "Note",
        }
    }

    /// Lines have the colour of the text.
    pub const fn has_color(self) -> bool {
        matches!(self, Self::Highlight | Self::Note)
    }
}

/// A marked passage. Books have no pages, so it is anchored to the text itself.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BookMark {
    pub id: Uuid,
    /// Counted from zero.
    pub chapter: usize,
    /// Where it starts and ends in the chapter, as EPUB addresses.
    pub start: String,
    pub end: String,
    /// The marked words. They find the passage again if the addresses do not.
    pub quote: String,
    pub kind: MarkKind,
    pub color: InkColor,
    pub note: Option<String>,
    /// In milliseconds since 1970.
    pub created: i64,
}

impl BookMark {
    /// What the list says: the note and the quote, whichever there are.
    pub fn excerpt(&self) -> String {
        let quote = self.quote.trim();
        match self.note.as_deref().map(str::trim).filter(|note| !note.is_empty()) {
            Some(note) if quote.is_empty() => note.to_owned(),
            Some(note) => format!("{note}\n“{quote}”"),
            None if quote.is_empty() => self.kind.label().to_owned(),
            None => quote.to_owned(),
        }
    }
}

impl InkColor {
    /// Behind the marked words of a book.
    pub const fn behind_text(self) -> &'static str {
        match self {
            Self::Yellow | Self::Black => "rgba(255, 224, 66, 0.44)",
            Self::Green => "rgba(104, 214, 125, 0.36)",
            Self::Blue => "rgba(96, 178, 250, 0.36)",
            Self::Pink => "rgba(244, 130, 170, 0.38)",
        }
    }

    /// The line below a note, and around a mark one has jumped to.
    pub const fn around_text(self) -> &'static str {
        match self {
            Self::Yellow | Self::Black => "#E5B800",
            Self::Green => "#2EA84A",
            Self::Blue => "#2B7DE9",
            Self::Pink => "#E04882",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_list_shows_the_note_above_the_quote() {
        let mut mark = BookMark {
            id: Uuid::nil(),
            chapter: 0,
            start: String::new(),
            end: String::new(),
            quote: " once upon ".into(),
            kind: MarkKind::Note,
            color: InkColor::Yellow,
            note: Some(" Nice ".into()),
            created: 0,
        };
        assert_eq!(mark.excerpt(), "Nice\n“once upon”");
        mark.note = None;
        assert_eq!(mark.excerpt(), "once upon");
        mark.quote.clear();
        assert_eq!(mark.excerpt(), "Note");
    }
}
