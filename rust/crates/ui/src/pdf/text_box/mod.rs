//! Boxes with text on a page.
//!
//! * `view` shows one, `editor` is for writing in it.
//! * `measure` finds out how high the words are.
//! * `format` changes how boxes look, `panel` has the controls for that.

mod editor;
mod format;
mod measure;
pub mod panel;
mod view;

pub use editor::BoxEditor;
pub use view::{BoxView, position};
