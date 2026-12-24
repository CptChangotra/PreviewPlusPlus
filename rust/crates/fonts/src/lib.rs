//! Fonts for text that is written on pages.
//!
//! * [`Library`] knows the fonts of this computer.
//! * [`Face`] is one of them, opened.
//! * [`lay_out`] breaks text into lines of glyphs, in any script and direction.
//! * [`subset`] makes a small font of only the glyphs in use, for PDFs.
//!
//! The macOS app leaves all of this to CoreText.

mod embed;
mod face;
mod library;
mod standard;
mod text;

pub use embed::{Subset, subset};
pub use face::Face;
pub use library::{Font, Library};
pub use standard::Standard;
pub use text::{Glyph, Layout, Line, Run, lay_out};
