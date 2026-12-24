//! PDF pages, text and annotations.
//!
//! All geometry is in *page space*: PDF points with the origin at the top left of
//! the page as the reader sees it, after cropping and rotation. The `pdf` crate
//! alone knows how that maps to a file's own coordinates.

mod annotation;
mod color;
mod dark_page;
mod edit;
mod embed;
mod export;
mod geometry;
mod info;
mod placement;
mod signature;
mod text;
mod text_box;

pub use annotation::{Annotation, AnnotationShape, Figure, MarkupStyle, NOTE_SIZE};
pub use color::InkColor;
pub use dark_page::on_dark_page;
pub use edit::{PageStyle, PdfEdit, PdfEditRequest, RedactionMark};
pub use embed::{EMBED_HEIGHTS, PdfEmbed};
pub use export::{ExportRequest, PdfExport};
pub use geometry::{Point, Rect};
pub use info::{OutlineItem, PageLink, PageLinkTarget, PageSize, PdfInfo};
pub use placement::{Grip, Placement};
pub use signature::{NewSignature, SavedSignature};
pub use text::{PageMatch, PageMatches, TextLine, Word};
pub use text_box::{Rgba, TEXT_BOX_INSET, TextAlign, TextBoxPreset, TextBoxSettings, TextBoxStyle};
