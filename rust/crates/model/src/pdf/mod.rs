//! PDF pages, text and annotations.
//!
//! All geometry is in *page space*: PDF points with the origin at the top left of
//! the page as the reader sees it, after cropping and rotation. The `pdf` crate
//! alone knows how that maps to a file's own coordinates.

mod annotation;
mod color;
mod edit;
mod geometry;
mod info;
mod text;

pub use annotation::{Annotation, AnnotationShape, Figure, MarkupStyle, NOTE_SIZE, TEXT_BOX_LEADING, TEXT_BOX_PADDING};
pub use color::InkColor;
pub use edit::{PageStyle, PdfEdit, PdfEditRequest, RedactionMark, RedactionRequest};
pub use geometry::{Point, Rect};
pub use info::{OutlineItem, PageLink, PageLinkTarget, PageSize, PdfInfo};
pub use text::{PageMatch, TextLine, Word};
