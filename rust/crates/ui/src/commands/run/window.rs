//! Commands that have nothing to do with the kind of the open document.

use super::super::Command;
use crate::{
    api,
    state::{App, Overlay, Screen, Side},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    document::DocumentKind,
    session::{Session, Tab},
    window::Start,
};

impl Command {
    /// Whether the command was one of these.
    pub(super) fn run_in_window(self, app: App) -> bool {
        let session = |change: &dyn Fn(&mut Session)| app.session.update(|session| change(session));
        let active = app.session.with_untracked(|session| session.active_tab);
        match self {
            Self::NewWindow => app.open_window(Start::Welcome),
            Self::NewSoloWindow => app.open_window(Start::Solo),
            Self::NewDocument => app.new_document(),
            Self::NewNote => app.new_untitled_note(),
            Self::NewGroup => app.new_group(),
            Self::ExitGroup => app.exit_group(),
            Self::OpenFile => app.pick_document(),
            Self::OpenWorkspace => app.pick_workspace(),
            Self::QuickOpen => app.show_overlay(Overlay::QuickOpen { folder: None }),
            Self::FindInWorkspace => app.show_overlay(Overlay::Search { query: String::new() }),
            Self::Settings => app.show_overlay(Overlay::Settings),
            Self::Shortcuts => app.show_overlay(Overlay::Shortcuts),
            Self::Tour => app.offer_tour(),
            Self::CheckForUpdates => app.check_for_updates(),
            Self::SignOut => spawn_local(async move {
                let _ = api::logout().await;
                app.screen.set(Screen::SignIn);
            }),
            Self::ReopenClosed => app.reopen_closed(),
            // Files come back only when the document has nothing left to undo.
            Self::Undo if !untrack(|| app.can_undo_in_document()) => app.restore_trashed(),
            Self::CloseTab => match active {
                Some(tab) => app.close_tab(tab),
                None => app.close_window(),
            },
            Self::ToggleFullScreen => app.toggle_full_screen(),
            Self::ToggleLeftIsland => app.toggle_left_island(),
            Self::ToggleRightIsland => app.toggle_right_island(),
            Self::ToggleTools => app.toggle_tools(),
            Self::ToggleTerminal(placement) => app.toggle_terminal_at(placement),
            Self::DockTerminal(placement) => app.move_terminal(placement),
            Self::NewTerminalTab => app.open_terminal_tab(),
            Self::PictureInPicture => app.toggle_floating_focused(),
            Self::Thumbnails => app.toggle_thumbnails(),
            Self::Space(space) => {
                app.open_island(Side::Left, true);
                session(&|session| session.sidebar.panel = space);
            }
            Self::Ask(site) => {
                app.change_settings(|settings| settings.choose_ask_site(site));
                app.ask_site(site);
            }
            Self::GraphView => app.open_graph(),
            Self::SplitPane => session(&|session| {
                if let Some(partner) = session.split_partner() {
                    session.split_with(partner);
                }
            }),
            Self::CloseSplitPane => session(&|session| {
                let pane = session.active().filter(|tab| tab.is_split()).and_then(Tab::focused).map(|pane| pane.id);
                pane.into_iter().for_each(|pane| session.separate(pane));
            }),
            Self::Back => app.go(false),
            Self::Forward => app.go(true),
            Self::Tab(number) => session(&|session| session.activate_position(usize::from(number) - 1)),
            Self::NextTab => session(&|session| session.step(1)),
            Self::PreviousTab => session(&|session| session.step(-1)),
            Self::MoveTabLeft => session(&|session| shift(session, -1)),
            Self::MoveTabRight => session(&|session| shift(session, 1)),
            Self::Tag(tag) => {
                let path = app.session.with_untracked(|session| {
                    session.focused().filter(|pane| pane.kind != DocumentKind::Graph).map(|pane| pane.path.clone())
                });
                if let Some(path) = path {
                    // The same tag again takes it away.
                    let next = Some(tag).filter(|tag| untrack(|| app.tag_of(&path)) != Some(*tag));
                    app.set_tag(path, next);
                }
            }
            Self::FormulaLibrary => app.change_settings(|settings| settings.notes.formula_library ^= true),
            _ => return false,
        }
        true
    }
}

/// Moves the focused document one place.
fn shift(session: &mut Session, by: isize) {
    if let Some(pane) = session.focused().map(|pane| pane.id) {
        session.shift(pane, by);
    }
}
