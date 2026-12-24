//! Lines of cells (Swift: TerminalCell.swift).

mod cell;
mod color;
mod line;
mod width;

pub use cell::{Cell, Flags, Style};
pub use color::Color;
pub use line::Line;
pub use width::columns;
