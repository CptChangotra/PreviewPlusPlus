//! What a PDF is made of: pages, chapters and links.

use super::Rect;
use crate::document::FileVersion;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PdfInfo {
    pub version: FileVersion,
    pub pages: Vec<PageSize>,
    /// One name per page, like "iv". Empty when the document only counts its pages.
    #[serde(default)]
    pub labels: Vec<String>,
    pub outline: Vec<OutlineItem>,
    /// Encrypted files open read-only, because saving would drop the encryption.
    pub read_only: bool,
    pub can_undo: bool,
    pub can_redo: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct PageSize {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OutlineItem {
    pub title: String,
    pub page: usize,
    pub level: usize,
}

/// A clickable area, from the file itself.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PageLink {
    pub page: usize,
    pub bounds: Rect,
    pub target: PageLinkTarget,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PageLinkTarget {
    Page(usize),
    Url(String),
}
