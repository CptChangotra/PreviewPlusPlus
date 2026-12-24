//! Searching inside every file of a workspace.

use crate::document::DocumentKind;
use serde::{Deserialize, Serialize};
use std::ops::Range;

/// How many matches are listed.
pub const MOST_HITS: usize = 1000;

/// One step of a search. The text of a whole library takes a while, so it comes in parts.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchRequest {
    pub query: String,
    pub options: FindOptions,
    /// Leaves out all files of other kinds.
    pub kind: Option<DocumentKind>,
    pub stage: SearchStage,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SearchStage {
    /// The names of the files.
    Names,
    /// What is in the files of one kind.
    Texts(DocumentKind),
    /// A scan whose text has to be recognised first.
    Scan(Scan),
}

impl SearchStage {
    /// What to ask for, in this order. The scans follow when they are known.
    pub fn all(kind: Option<DocumentKind>) -> Vec<Self> {
        use DocumentKind::{Epub, Image, Json, Markdown, Pdf, Text};
        let kinds = [Markdown, Text, Json, Epub, Pdf, Image];
        let wanted = kinds.into_iter().filter(|known| kind.is_none_or(|kind| kind == *known));
        [Self::Names].into_iter().chain(wanted.map(Self::Texts)).collect()
    }
}

/// A page without a text of its own, or a picture.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Scan {
    pub path: String,
    pub page: usize,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchHit {
    pub path: String,
    pub kind: DocumentKind,
    /// `None` is the file as a whole: its name, or the text in a picture.
    pub place: Option<Place>,
    pub is_name: bool,
    pub snippet: String,
    /// The match in the snippet, in bytes.
    pub highlight: Range<usize>,
    /// The match in the text of the note or chapter, in bytes.
    pub range: Range<usize>,
    /// How many matches come before it on the same page or in the same chapter.
    pub nth: usize,
    /// Some PDFs do not allow it.
    pub can_copy: bool,
}

impl SearchHit {
    /// The words that were found.
    pub fn matched(&self) -> &str {
        self.snippet.get(self.highlight.clone()).unwrap_or_default()
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchResults {
    pub hits: Vec<SearchHit>,
    /// What could only be searched after its text has been recognised.
    pub scans: Vec<Scan>,
}

/// Where in the document a hit is. Counted from zero.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Place {
    Line(usize),
    Page(usize),
    Chapter(usize),
}

impl Place {
    /// "Page 3", counted from one the way people do.
    pub fn label(self) -> String {
        match self {
            Self::Line(n) => format!("Line {}", n + 1),
            Self::Page(n) => format!("Page {}", n + 1),
            Self::Chapter(n) => format!("Chapter {}", n + 1),
        }
    }
}

/// How the find bar compares.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(default)]
pub struct FindOptions {
    pub match_case: bool,
    pub whole_word: bool,
    pub regex: bool,
    /// Ignores accents and spaces.
    pub relaxed: bool,
}

/// Looks for words in a text that may not be saved yet.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FindRequest {
    pub text: String,
    pub query: String,
    pub options: FindOptions,
}
