//! Changes to a PDF, as the interface asks for them.

use super::{AnnotationShape, InkColor, Rect};
use crate::document::FileVersion;
use serde::{Deserialize, Serialize};

/// One undoable change to a PDF.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum PdfEdit {
    AddAnnotation {
        page: usize,
        color: InkColor,
        shape: AnnotationShape,
    },
    UpdateAnnotation {
        id: String,
        color: InkColor,
        shape: AnnotationShape,
    },
    RemoveAnnotations {
        ids: Vec<String>,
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
    /// Copies every page of another PDF in the workspace.
    ImportPages {
        source: String,
        at: usize,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PageStyle {
    Blank,
    Ruled,
    Grid,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PdfEditRequest {
    pub base: FileVersion,
    pub edit: PdfEdit,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RedactionRequest {
    pub base: FileVersion,
    pub marks: Vec<RedactionMark>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct RedactionMark {
    pub page: usize,
    pub rect: Rect,
}
