//! What is shown while nothing is open (Swift: WorkspaceWindowView+Startup.swift).
//!
//! * `recents` are the cards with recent files and books.
//! * `countdown` offers the workspaces for a few seconds.

mod countdown;
mod recents;

pub use countdown::CountdownCard;

use crate::{
    commands::Command,
    state::use_app,
    widgets::{Glyph, Icon, Keycaps},
};
use leptos::prelude::*;
use model::app::APP_NAME;
use recents::Recents;

const HINTS: [(Command, &str); 5] = [
    (Command::NewWindow, "New Window"),
    (Command::OpenFile, "Open File"),
    (Command::OpenWorkspace, "Open Workspace"),
    (Command::ToggleLeftIsland, "Sidebar"),
    (Command::ToggleRightIsland, "Tools"),
];

#[component]
pub fn Welcome() -> impl IntoView {
    let app = use_app();
    let button = move |command: Command, glyph: Glyph, label: &'static str, class: &'static str| {
        view! {
            <button type="button" class=class disabled=move || !command.is_available(app) on:click=move |_| command.run(app)>
                <Icon glyph=glyph />
                {label}
            </button>
        }
    };
    let hint = move |(command, label): (Command, &'static str)| {
        let keys = Signal::derive(move || command.shown_keys(app).map(|keys| keys.parts()).unwrap_or_default());
        view! {
            <button type="button" on:click=move |_| command.run(app)>
                <Keycaps keys />
                {label}
            </button>
        }
    };
    view! {
        <div class="welcome">
            <Icon glyph=Glyph::RichDocument />
            <hgroup>
                <h1>{APP_NAME}</h1>
                <p>"PDF reading, editing, and Markdown notes. Workspaces are optional."</p>
            </hgroup>
            <div class="welcome-buttons">
                {button(Command::OpenFile, Glyph::Document, "Open File…", "primary")}
                {button(Command::NewDocument, Glyph::Compose, "New (.md / .pdf)", "")}
                {button(Command::OpenWorkspace, Glyph::Folder, "Open Workspace…", "")}
            </div>
            <div class="welcome-hints">{HINTS.map(hint).collect_view()}</div>
            <div class="welcome-hints">{hint((Command::Shortcuts, "Keyboard Shortcuts"))}</div>
            <Show when=move || app.is_solo()>
                <Recents />
            </Show>
        </div>
    }
}
