//! Everything that has a keyboard shortcut.
//!
//! One table drives the shortcuts, the command list and the guide, so they cannot disagree.

mod keys;

pub use keys::Keys;

use crate::{
    browser::on_window_key,
    state::{App, Overlay, Screen},
};
use leptos::prelude::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Command {
    QuickOpen,
    Search,
    NewNote,
    OpenGraph,
    CloseTab,
    ReopenTab,
    NextTab,
    PreviousTab,
    ToggleSidebar,
    ToggleDetails,
    Settings,
    Shortcuts,
}

impl Command {
    pub const ALL: [Self; 12] = [
        Self::QuickOpen,
        Self::Search,
        Self::NewNote,
        Self::OpenGraph,
        Self::CloseTab,
        Self::ReopenTab,
        Self::NextTab,
        Self::PreviousTab,
        Self::ToggleSidebar,
        Self::ToggleDetails,
        Self::Settings,
        Self::Shortcuts,
    ];

    pub const fn label(self) -> &'static str {
        match self {
            Self::QuickOpen => "Open a file by name",
            Self::Search => "Search inside all files",
            Self::NewNote => "New note",
            Self::OpenGraph => "Show the graph",
            Self::CloseTab => "Close tab",
            Self::ReopenTab => "Reopen closed tab",
            Self::NextTab => "Next tab",
            Self::PreviousTab => "Previous tab",
            Self::ToggleSidebar => "Show or hide files",
            Self::ToggleDetails => "Show or hide backlinks and tags",
            Self::Settings => "Settings",
            Self::Shortcuts => "Keyboard shortcuts",
        }
    }

    /// Browsers keep Ctrl+W, Ctrl+T and Ctrl+N for themselves, hence the Alt keys.
    pub const fn keys(self) -> Keys {
        match self {
            Self::QuickOpen => Keys::ctrl("p"),
            Self::Search => Keys::ctrl("f").with_shift(),
            Self::NewNote => Keys::alt("n"),
            Self::OpenGraph => Keys::alt("g"),
            Self::CloseTab => Keys::alt("w"),
            Self::ReopenTab => Keys::alt("t").with_shift(),
            Self::NextTab => Keys::alt("."),
            Self::PreviousTab => Keys::alt(","),
            Self::ToggleSidebar => Keys::ctrl("\\"),
            Self::ToggleDetails => Keys::alt("\\"),
            Self::Settings => Keys::ctrl(","),
            Self::Shortcuts => Keys::plain("F1"),
        }
    }

    pub fn run(self, app: App) {
        match self {
            Self::QuickOpen => app.show_overlay(Overlay::QuickOpen),
            Self::Search => app.show_overlay(Overlay::Search),
            Self::NewNote => app.ask_new_note(String::new()),
            Self::OpenGraph => app.open_graph(),
            Self::CloseTab => app.session.update(|session| {
                if let Some(pane) = session.focused().map(|pane| pane.id) {
                    session.close_pane(pane);
                }
            }),
            Self::ReopenTab => app.session.update(|session| session.reopen()),
            Self::NextTab => app.session.update(|session| session.step(1)),
            Self::PreviousTab => app.session.update(|session| session.step(-1)),
            Self::ToggleSidebar => app.session.update(|session| session.sidebar.left_open ^= true),
            Self::ToggleDetails => app.session.update(|session| session.sidebar.right_open ^= true),
            Self::Settings => app.show_overlay(Overlay::Settings),
            Self::Shortcuts => app.show_overlay(Overlay::Shortcuts),
        }
    }
}

pub fn listen(app: App) {
    on_window_key(move |event| {
        if app.screen.get_untracked() != Screen::Ready {
            return;
        }
        if let Some(command) = Command::ALL.into_iter().find(|command| command.keys().matches(&event)) {
            event.prevent_default();
            command.run(app);
        }
    });
}
