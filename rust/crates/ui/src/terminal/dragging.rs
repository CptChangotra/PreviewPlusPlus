//! Moving the terminal to another side of the window.

use crate::{
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::terminal::TerminalPlacement;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Drag {
    pub at: (f64, f64),
    /// Where it would land.
    pub target: Option<TerminalPlacement>,
}

/// Marks where the dragged terminal lands.
#[component]
pub fn DropHint(placement: TerminalPlacement) -> impl IntoView {
    let app = use_app();
    let is_target = Memo::new(move |_| app.terminals.drag.get().is_some_and(|drag| drag.target == Some(placement)));
    let is_right = placement == TerminalPlacement::Right;
    view! {
        <div
            class="terminal-drop"
            class:right=is_right
            class:target=is_target
            style:width=move || is_right.then(|| format!("{}px", app.terminal_width()))
            style:height=move || (!is_right).then(|| format!("{}px", app.terminal_height()))
            aria-hidden="true"
        ></div>
    }
}

/// The terminal under the pointer while it is dragged.
#[component]
pub fn DragChip() -> impl IntoView {
    let app = use_app();
    move || {
        app.terminals.drag.get().map(|Drag { at: (x, y), .. }| {
            view! {
                <div class="terminal-chip" style:left=format!("{x}px") style:top=format!("{y}px") aria-hidden="true">
                    <Icon glyph=Glyph::Terminal small=true />
                    "Terminal"
                </div>
            }
        })
    }
}
