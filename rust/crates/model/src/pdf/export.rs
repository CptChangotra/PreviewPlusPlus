//! New files made from a PDF, which itself stays as it is.
//!
//! Swift: WorkspaceSessionController+DocumentExport.swift, +PDFRedaction.swift, +PDFPages.swift

use super::RedactionMark;
use crate::{document::FileVersion, file::file_stem};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ExportRequest {
    pub base: FileVersion,
    /// Where it goes and how it is called. A name that is taken gets a number.
    pub folder: String,
    pub name: String,
    pub export: PdfExport,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PdfExport {
    Copy,
    /// The annotations become part of the pages.
    Flattened,
    /// Pages become pictures without what was marked.
    Redacted(Vec<RedactionMark>),
    /// Only some of the pages.
    Pages(Vec<usize>),
    /// A note with the text.
    Markdown,
}

impl PdfExport {
    pub const fn extension(&self) -> &'static str {
        match self {
            Self::Markdown => "md",
            _ => "pdf",
        }
    }

    /// The name that is offered for a file made from `path`.
    pub fn name_for(&self, path: &str) -> String {
        let ending = match self {
            Self::Copy | Self::Markdown => "",
            Self::Flattened => "-flattened",
            Self::Redacted(_) => "-redacted",
            Self::Pages(_) => " (Extracted)",
        };
        format!("{}{ending}.{}", file_stem(path), self.extension())
    }

    /// Whatever was typed, the name says what kind of file this is.
    pub fn complete(&self, name: &str) -> String {
        let has_extension = name.rsplit_once('.').is_some_and(|(_, end)| end.eq_ignore_ascii_case(self.extension()));
        if has_extension { name.to_owned() } else { format!("{name}.{}", self.extension()) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exports_have_names_of_their_own() {
        let name = |export: PdfExport| export.name_for("Lectures/Groups.pdf");
        assert_eq!(name(PdfExport::Copy), "Groups.pdf");
        assert_eq!(name(PdfExport::Flattened), "Groups-flattened.pdf");
        assert_eq!(name(PdfExport::Redacted(Vec::new())), "Groups-redacted.pdf");
        assert_eq!(name(PdfExport::Pages(vec![1])), "Groups (Extracted).pdf");
        assert_eq!(name(PdfExport::Markdown), "Groups.md");
    }

    #[test]
    fn names_keep_their_kind() {
        assert_eq!(PdfExport::Copy.complete("Version 2.5"), "Version 2.5.pdf");
        assert_eq!(PdfExport::Copy.complete("Paper.PDF"), "Paper.PDF");
        assert_eq!(PdfExport::Markdown.complete("Paper.pdf"), "Paper.pdf.md");
    }
}
