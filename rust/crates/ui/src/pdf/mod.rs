//! Reading and annotating PDFs.
//!
//! The server draws the pages, annotations included, so what is on screen is what is in
//! the file. This module lays the pictures out and adds what is still in motion: the
//! selection, the shape being drawn, the box being dragged.
//!
//! * `document` is the file: its pages, annotations and the queue of edits.
//! * `viewer` is one view of it: scroll position, tool, selection.
//! * `pointer` is what dragging and clicking does, `actions` what menus and buttons do.
//! * `page` shows a page, `text_box` and `note` are for writing on it.
//! * `embedded` is a small viewer for PDFs within notes.
//! * `geometry` is plain mathematics, with tests.

mod actions;
mod context_menu;
mod document;
mod embedded;
mod find;
mod follower;
mod geometry;
mod keyboard;
mod note;
mod page;
mod page_pill;
mod pointer;
mod redaction;
mod selection_bar;
mod text_box;
mod thumbnails;
mod tools;
mod view;
mod viewer;

pub use actions::PictureChange;
pub use embedded::{EmbedAction, EmbeddedPdf, Remembered};
pub use text_box::panel::{Change, Format, FormatControls};
pub use thumbnails::Thumbnail;
pub use tools::Tool;
pub use view::PdfView;
pub use viewer::Viewer;
