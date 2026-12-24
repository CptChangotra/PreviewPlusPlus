//! Document formats and study status tags.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DocumentKind {
    Pdf,
    Markdown,
    Text,
    Rtf,
    Json,
    Epub,
    Image,
    /// The knowledge graph, which opens in a tab but is not a file.
    Graph,
}

impl DocumentKind {
    /// Every kind that is a file on disk.
    pub const FILES: [Self; 7] =
        [Self::Pdf, Self::Markdown, Self::Text, Self::Rtf, Self::Json, Self::Epub, Self::Image];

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
            Self::Rtf => &["rtf"],
            Self::Json => &["json"],
            Self::Epub => &["epub"],
            Self::Image => &["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp", "svg"],
            Self::Graph => &[],
        }
    }

    pub const fn label(self) -> &'static str {
        match self {
            Self::Pdf => "PDF",
            Self::Markdown => "Markdown",
            Self::Text => "Text",
            Self::Rtf => "RTF",
            Self::Json => "JSON",
            Self::Epub => "EPUB",
            Self::Image => "Image",
            Self::Graph => "Graph",
        }
    }

    /// What the search calls all files of this kind.
    pub const fn search_label(self) -> &'static str {
        match self {
            Self::Image => "Images",
            _ => self.label(),
        }
    }

    /// Formats edited in the text editor.
    pub const fn is_editable_text(self) -> bool {
        matches!(self, Self::Markdown | Self::Text | Self::Rtf | Self::Json)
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

    /// What file names end in, so that the tag is still there on another computer.
    const fn ending(self) -> &'static str {
        match self {
            Self::Todo => " #todo",
            Self::Doing => " #doing",
            Self::Done => " #done",
        }
    }
}

/// `name` with another tag at the end: "Essay.md" becomes "Essay #todo.md".
pub fn tagged_name(name: &str, before: Option<StatusTag>, tag: Option<StatusTag>) -> String {
    let (stem, extension) = match name.rsplit_once('.') {
        Some((stem, _)) if !stem.is_empty() => name.split_at(stem.len()),
        _ => (name, ""),
    };
    let stem = before.and_then(|before| stem.strip_suffix(before.ending())).unwrap_or(stem);
    let ending = tag.map_or("", StatusTag::ending);
    let ending = if stem.ends_with(ending) { "" } else { ending };
    format!("{stem}{ending}{extension}")
}

/// The name of a document without its tag, which is how links know it.
pub fn untagged(stem: &str) -> &str {
    StatusTag::ALL
        .iter()
        .find_map(|tag| stem.strip_suffix(tag.ending()))
        .filter(|rest| !rest.is_empty())
        .unwrap_or(stem)
}

/// A fingerprint of a file's content. Edits name the version they were based on,
/// so a change made by another program is never silently overwritten.
#[derive(Clone, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(transparent)]
pub struct FileVersion(pub String);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_kinds_by_extension_in_any_case() {
        assert_eq!(DocumentKind::detect("a/Slides.PDF"), Some(DocumentKind::Pdf));
        assert_eq!(DocumentKind::detect("notes.v2.md"), Some(DocumentKind::Markdown));
        assert_eq!(DocumentKind::detect("Photo.HEIC"), Some(DocumentKind::Image));
        assert_eq!(DocumentKind::detect("Lecture.RTF"), Some(DocumentKind::Rtf));
        assert_eq!(DocumentKind::detect("Rich.rtfd"), None);
        assert_eq!(DocumentKind::detect("archive.tar"), None);
        assert_eq!(DocumentKind::detect("folder.pdf/README"), None);
    }

    #[test]
    fn names_end_in_their_tag() {
        use StatusTag::{Doing, Todo};
        assert_eq!(tagged_name("Essay.md", None, Some(Todo)), "Essay #todo.md");
        assert_eq!(tagged_name("Essay #todo.md", Some(Todo), Some(Doing)), "Essay #doing.md");
        assert_eq!(tagged_name("Essay #doing.md", Some(Doing), None), "Essay.md");
        assert_eq!(tagged_name("v1.2 Essay", None, Some(Todo)), "v1 #todo.2 Essay");
        assert_eq!(tagged_name("Essay #todo.md", None, Some(Todo)), "Essay #todo.md", "not twice");
        assert_eq!(tagged_name("Essay #todo.md", None, None), "Essay #todo.md", "someone's own name");
        assert_eq!(
            (untagged("Essay #done"), untagged("Essay #1"), untagged(" #todo")),
            ("Essay", "Essay #1", " #todo")
        );
    }
}
