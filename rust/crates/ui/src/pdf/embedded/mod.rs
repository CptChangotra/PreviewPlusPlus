//! A small viewer for a PDF that is shown within a note.
//!
//! Swift: EmbeddedPDF.swift (EmbeddedPDFBlockView)
//!
//! * `state` is what it shows and where, `view` how it looks around the pages, `page` a page.
//! * `pointer` selects words, `menu` is what a right click offers.
//! * `highlights` are marks that are only seen here until they are written into the file.
//! * `fit` is plain mathematics, with tests.

mod fit;
mod highlights;
mod menu;
mod page;
mod pointer;
mod state;
mod view;

pub use state::Remembered;
pub use view::EmbeddedPdf;

/// What the note itself has to do.
#[derive(Clone, Copy, Debug)]
pub enum EmbedAction {
    Open,
    EditSource,
    Resize(u32),
}
