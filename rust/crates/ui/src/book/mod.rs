//! Reading books (Swift: EPUBReaderView.swift).
//!
//! `document` is the open book. `look`, `marks`, `memory`, `finding` and `travel` are what can be done
//! with it, `page` is the frame with the chapter, and the rest is what lies around it.

mod appearance;
mod document;
mod finding;
mod look;
mod mark_card;
mod marks;
mod memory;
mod page;
mod script;
mod style;
mod toolbar;
mod travel;
mod view;

pub use document::BookDocument;
pub use look::theme_name;
pub use marks::{dot, glyph, is_for_books};
pub use view::BookView;
