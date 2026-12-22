//! Searching inside every file of a workspace.

use crate::document::DocumentKind;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchHit {
    pub path: String,
    pub kind: DocumentKind,
    pub place: Place,
    pub snippet: String,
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

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SearchResults {
    pub hits: Vec<SearchHit>,
    /// More matches exist than are listed.
    pub truncated: bool,
}
