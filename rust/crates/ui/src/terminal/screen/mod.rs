//! Draws a shell's grid and turns keys, clicks and scrolling into what its program expects
//! (Swift: TerminalView.swift).
//!
//! * `view` puts everything together. `drawing` paints, with `boxes` for shapes and `theme` for colours.
//! * `metrics` knows where each character is, `selection` which ones are selected.
//! * `keyboard`, `pointer` and `scrollbar` take what the user does.

mod boxes;
mod drawing;
mod keyboard;
mod metrics;
mod pointer;
mod scrollbar;
mod selection;
mod theme;
mod view;

pub use view::ShellScreen;
