//! Reading and annotating PDFs.
//!
//! The server draws the pages, annotations included, so what is on screen is what is in
//! the file. This module lays the pictures out and adds what is still in motion: the
//! selection, the shape being drawn, the box being dragged.
//!
//! * `document` is the file: its pages, annotations and the queue of edits.
//! * `viewer` is one view of it: scroll position, tool, selection.
//! * `placing` gets pictures and signatures ready to be put on a page.
//! * `layout`, `selection` and `eraser` are plain geometry, with tests.

mod actions;
mod document;
mod drawing;
mod editors;
mod eraser;
mod find;
mod keyboard;
mod layout;
mod page;
mod placing;
mod pointer;
mod redaction;
mod selection;
mod selection_bar;
mod toolbar;
mod tools;
mod view;
mod viewer;

pub use tools::Tool;
pub use view::PdfView;
pub use viewer::Viewer;
