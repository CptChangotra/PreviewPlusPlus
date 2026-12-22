//! Document formats and study status tags.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DocumentKind {
    Pdf,
    Markdown,
    Text,
    Json,
    Epub,
    Image,
    /// The knowledge graph, which opens in a tab but is not a file.
    Graph,
}

impl DocumentKind {
    /// Every kind that is a file on disk.
    pub const FILES: [Self; 6] = [Self::Pdf, Self::Markdown, Self::Text, Self::Json, Self::Epub, Self::Image];

    /// Recognises a file by its extension. `None` means the app cannot open it.
    pub fn detect(path: &str) -> Option<Self> {
        let name = path.rsplit(['/', '\\']).next()?;
        let (_, extension) = name.rsplit_once('.')?;
        let extension = extension.to_lowercase();
        Self::FILES.into_iter().find(|kind| kind.extensions().contains(&extension.as_str()))
    }

    pub const fn extensions(self) -> &'static [&'static str] {
        match self {
            Self::Pdf => &["pdf"],
            Self::Markdown => &["md", "markdown", "mdown", "mkd"],
            Self::Text => &["txt", "text"],
            Self::Json => &["json"],
            Self::Epub => &["epub"],
            Self::Image => &["png", "jpg", "jpeg", "gif", "webp", "bmp", "svg"],
            Self::Graph => &[],
        }
    }

    pub const fn label(self) -> &'static str {
        match self {
            Self::Pdf => "PDF",
            Self::Markdown => "Markdown",
            Self::Text => "Text",
            Self::Json => "JSON",
            Self::Epub => "EPUB",
            Self::Image => "Image",
            Self::Graph => "Graph",
        }
    }

    /// Formats edited in the text editor.
    pub const fn is_editable_text(self) -> bool {
        matches!(self, Self::Markdown | Self::Text | Self::Json)
    }
}

/// Where a document stands in the user's study workflow.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StatusTag {
    Todo,
    Doing,
    Done,
}

impl StatusTag {
    pub const ALL: [Self; 3] = [Self::Todo, Self::Doing, Self::Done];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Todo => "Todo",
            Self::Doing => "Doing",
            Self::Done => "Done",
        }
    }
}

/// A fingerprint of a file's content. Edits name the version they were based on,
/// so a change made by another program is never silently overwritten.
#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(transparent)]
pub struct FileVersion(pub String);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_kinds_by_extension_in_any_case() {
        assert_eq!(DocumentKind::detect("a/Slides.PDF"), Some(DocumentKind::Pdf));
        assert_eq!(DocumentKind::detect("notes.v2.md"), Some(DocumentKind::Markdown));
        assert_eq!(DocumentKind::detect("archive.tar"), None);
        assert_eq!(DocumentKind::detect("folder.pdf/README"), None);
    }
}
