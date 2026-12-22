//! Adding, removing and rearranging pages.

mod arrange;
mod import;
pub mod raster;
pub mod study;
mod tree;

pub use arrange::{delete, duplicate, move_page, rotate};
pub use import::import;
pub use tree::PageTree;
