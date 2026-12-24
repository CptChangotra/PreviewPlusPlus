//! Books: their chapters, how they look, and what a reader leaves in them.

mod look;
mod mark;
mod memory;
mod palette;
mod place;

pub use look::{BookFont, BookLook, LineSpacing, Margins, Theme};
pub use mark::{BookMark, MarkKind};
pub use memory::{BookMemory, BookState};
pub use palette::Palette;
pub use place::{BookMatch, BookSpot};

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Book {
    pub title: String,
    pub author: Option<String>,
    pub chapters: Vec<Chapter>,
    /// Every page is a picture of its own size, such as in comics. Only its background can change.
    #[serde(default)]
    pub is_fixed: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Chapter {
    pub title: String,
    /// The chapter's file inside the book.
    pub href: String,
}
