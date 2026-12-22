//! PDF documents, in pure Rust.
//!
//! * [`PdfFile`] is an opened, immutable file: render it, read its text, list its annotations.
//! * [`edit::apply`] turns one file's bytes into another's. Nothing here touches the disk.
//! * [`redact::export`] builds a copy in which marked areas no longer exist.
//!
//! Reading and drawing is done by `hayro`, writing by `lopdf`.

mod annotations;
pub mod create;
pub mod edit;
mod error;
mod file;
mod navigation;
mod pages;
pub mod redact;
mod render;
mod space;
mod text;

pub use error::{PdfError, Result};
pub use file::PdfFile;
pub use render::{PageImage, RenderOptions};
