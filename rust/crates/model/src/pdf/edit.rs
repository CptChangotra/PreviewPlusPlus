//! Changes to a PDF, as the interface asks for them.

use super::{AnnotationShape, InkColor, Rect};
use crate::document::FileVersion;
use serde::{Deserialize, Serialize};

/// One undoable change to a PDF.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum PdfEdit {
    /// `id` is a new name, chosen by whoever adds it.
    AddAnnotation {
        id: String,
        page: usize,
        color: InkColor,
        shape: AnnotationShape,
    },
    /// `page` is where it is from now on.
    UpdateAnnotation {
        id: String,
        page: usize,
        color: InkColor,
        shape: AnnotationShape,
    },
    RemoveAnnotations {
        ids: Vec<String>,
    },
    /// Changes to annotations that belong together. Undoing takes all of them back.
    Several {
        edits: Vec<PdfEdit>,
    },
    RotatePages {
        pages: Vec<usize>,
        degrees: i64,
    },
    DeletePages {
        pages: Vec<usize>,
    },
    DuplicatePages {
        pages: Vec<usize>,
    },
    /// Moves one page so that it ends up at `to`.
    MovePage {
        from: usize,
        to: usize,
    },
    InsertPage {
        at: usize,
        style: PageStyle,
    },
    /// Copies pages of another PDF in the workspace.
    ImportPages {
        source: String,
        at: usize,
        /// All of them, when it is empty.
        #[serde(default)]
        pages: Vec<usize>,
    },
}

impl PdfEdit {
    /// Whether the pages themselves stay as they are.
    pub const fn keeps_pages(&self) -> bool {
        matches!(
            self,
            Self::AddAnnotation { .. }
                | Self::UpdateAnnotation { .. }
                | Self::RemoveAnnotations { .. }
                | Self::Several { .. }
        )
    }

    /// The changes one by one.
    pub fn parts(&self) -> &[Self] {
        match self {
            Self::Several { edits } => edits,
            _ => std::slice::from_ref(self),
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PageStyle {
    #[default]
    Blank,
    Ruled,
    Grid,
}

impl PageStyle {
    pub const ALL: [Self; 3] = [Self::Blank, Self::Ruled, Self::Grid];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Blank => "Blank",
            Self::Ruled => "Ruled",
            Self::Grid => "Grid",
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PdfEditRequest {
    pub base: FileVersion,
    pub edit: PdfEdit,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct RedactionMark {
    pub page: usize,
    pub rect: Rect,
}
