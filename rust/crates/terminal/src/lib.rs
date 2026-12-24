//! What a terminal's window has to know: which character is where, in which colour.
//!
//! Swift: PreviewTerminal. The shell itself runs in the crate `shell`, and the interface draws the
//! grid. This crate knows neither.
//!
//! * `grid` holds lines of cells with their colours.
//! * `parser` splits a program's output into text and control sequences.
//! * `emulator` applies them to the screen and the scrollback above it.
//! * `keys` turns what the user does into what programs expect.
//! * `links` finds the file name or address under the pointer.

mod emulator;
mod grid;
pub mod keys;
mod links;
mod parser;

pub use emulator::{CursorShape, Effects, Emulator, Modes, MouseMode, Position, SCROLLBACK};
pub use grid::{Cell, Color, Flags, Line, Style};
pub use links::link_at;
