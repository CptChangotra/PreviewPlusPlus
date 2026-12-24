//! Writing and reading notes and other text files.
//!
//! * `document` is the text and its way to the disk and back.
//! * `editor` is where it is written, `preview` what it looks like.
//! * `armed` are formats that wait for words to be selected.
//! * `embeds` shows PDFs within a note.
//! * `links` says where its links lead, `position` which line is at the top.
//! * `rich` is what is different about rich text, `json` about JSON.
//! * `vim` turns keys into commands, if that is wanted.
//! * `completion` is the list next to the cursor, `math` helps with formulas.
//! * `finding` and `formatting` are what the find bar and the menus do.
//! * `editing`, `format`, `typing`, `pairs`, `offsets` and `words` are plain text logic, with tests.

mod armed;
mod completion;
mod document;
mod editing;
mod editor;
mod embeds;
mod finding;
mod format;
mod formatting;
mod json;
mod links;
mod math;
mod offsets;
mod pairs;
mod position;
mod preview;
mod problems;
mod recovery;
mod rich;
mod title;
mod typing;
mod view;
mod vim;
mod word_pill;
mod words;

pub use armed::Format;
pub use document::Status;
pub use editor::Editor;
pub use links::create_note;
pub use position::{scroller_of, top_line};
pub use preview::typeset;
pub use rich::{Panel as RichPanelKind, RichFormat, rich_html};
pub use view::NoteView;
