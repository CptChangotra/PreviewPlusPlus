//! Turns a choice from the library into LaTeX that fits the place where it goes.
//!
//! * `insert` puts a template into a note: with dollar signs among words, without them in a
//!   formula, and around whatever is selected.
//! * `boxes` shows in the preview what is still empty.
//! * `slots` fills the `▢` of a template, `table` makes templates for tables of any size.

mod boxes;
mod insert;
mod slots;
mod table;

pub use boxes::{boxes, with_boxes};
pub use insert::{Insertion, insert, is_among_words, is_open, replace};
pub use table::{first_size, has_columns, table};
