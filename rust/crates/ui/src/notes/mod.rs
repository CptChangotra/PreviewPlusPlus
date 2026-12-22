//! Writing and reading notes and other text files.
//!
//! * `document` is the text and its way to the disk and back.
//! * `editor` is where it is written, `preview` what it looks like.
//! * `completion` is the list next to the cursor, `math` helps with formulas.
//! * `editing`, `typing` and `offsets` are plain text logic, with tests.

mod completion;
mod document;
mod editing;
mod editor;
mod math;
mod offsets;
mod preview;
mod toolbar;
mod typing;
mod view;

pub use document::NoteDocument;
pub use view::NoteView;
