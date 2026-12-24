//! How a note looks while it is being written.
//!
//! The text stays exactly what it is, but it reads like a finished page: the signs of Markdown are
//! hidden until the cursor touches what they belong to, and formulas, tables and boxes stand where
//! their source is.
//!
//! * `parse` finds the parts of a note. That is only needed when the text changes.
//! * `draw` turns them into HTML, one element per line, for wherever the cursor is.
//! * `properties` reads the block at the top of a note.
//!
//! No I/O: the UI runs this as WebAssembly on every keystroke.
//!
//! Swift: MarkdownSyntaxHighlighter.swift, MarkdownEditorCoordinator+Live.swift

mod draw;
mod parse;
pub mod properties;

pub use draw::{Page, Row, View, draw, plain};
pub use parse::Note;

use pulldown_cmark::Options;

/// The class of a mark on a formula that cannot be drawn.
pub const WRONG: &str = "math-error";

/// The dialect. Everything that reads notes shares it, so that all of it agrees.
pub fn options() -> Options {
    Options::ENABLE_TABLES
        | Options::ENABLE_FOOTNOTES
        | Options::ENABLE_STRIKETHROUGH
        | Options::ENABLE_TASKLISTS
        | Options::ENABLE_MATH
        | Options::ENABLE_WIKILINKS
        | Options::ENABLE_YAML_STYLE_METADATA_BLOCKS
}
