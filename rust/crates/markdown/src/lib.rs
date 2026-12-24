//! Notes: Markdown with math, diagrams, `[[wikilinks]]` and `#tags`.
//!
//! * [`outline`] lists what a note contains, for the index.
//! * [`render`] turns it into safe HTML, asking a [`Resolver`] where links lead.

mod outline;
mod render;
mod resolver;
mod syntax;

pub use outline::{NoteLink, NoteTag, Outline, outline};
pub use render::{RenderStyle, render};
pub use resolver::{Resolver, split_anchor};
