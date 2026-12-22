//! The words on a page and what a search finds among them.

use super::Rect;
use serde::{Deserialize, Serialize};

/// A line of selectable text, split into words so each one sits exactly on the page.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct TextLine {
    pub words: Vec<Word>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Word {
    pub text: String,
    pub bounds: Rect,
}

impl TextLine {
    pub fn text(&self) -> String {
        self.words.iter().map(|word| word.text.as_str()).collect::<Vec<_>>().join(" ")
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PageMatch {
    pub page: usize,
    pub bounds: Rect,
    pub snippet: String,
}
