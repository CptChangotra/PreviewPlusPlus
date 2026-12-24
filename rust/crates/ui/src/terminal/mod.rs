//! The terminal (Swift: PreviewTerminal and TerminalPanelView.swift).
//!
//! * `shell` is one running shell and what is on its screen, `connection` its line to the server.
//! * `screen` draws it and takes keys and clicks.
//! * `panel` is what surrounds it: the row of shells, and the island at the bottom.
//! * `dragging` moves the panel to another side.
//!
//! `state::terminals` decides which shell is shown where.

mod connection;
mod dragging;
mod panel;
mod screen;
mod shell;

pub use dragging::{Drag, DragChip, DropHint};
pub use panel::{BottomTerminal, TerminalPanel};
pub use shell::Shell;

use crate::{
    commands::Command,
    state::use_app,
    widgets::{Glyph, MenuItem},
};
use leptos::prelude::*;
use model::terminal::TerminalPlacement;

/// Chooses where the terminal is docked, without dragging.
#[component]
pub fn PlacementItems() -> impl IntoView {
    let app = use_app();
    TerminalPlacement::ALL.map(|placement| {
        let command = Command::DockTerminal(placement);
        let glyph = if placement == TerminalPlacement::Right { Glyph::DockRight } else { Glyph::DockBottom };
        view! {
            <MenuItem
                label=placement.title()
                glyph=glyph
                checked=Signal::derive(move || command.is_on(app))
                press=move |()| request_animation_frame(move || command.run(app))
            />
        }
    })
}
