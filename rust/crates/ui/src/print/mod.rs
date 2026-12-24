//! Printing. Notes get a sheet with options first; PDFs and pictures go straight to the print dialog.

mod cuts;
mod dom;
mod footnotes;
mod layout;
mod options;
mod pictures;
mod printer;
mod sheet;

pub use pictures::{print_pdf, print_picture};
pub use sheet::PrintSheet;
