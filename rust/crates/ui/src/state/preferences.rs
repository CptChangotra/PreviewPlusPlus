//! What the settings mean for the open workspace.

use super::App;
use crate::api;
use leptos::{prelude::*, task::spawn_local};
use model::{
    session::{SidebarPanel, ViewState},
    settings::Settings,
    workspace::WorkspaceKind,
};

impl App {
    pub fn change_settings(self, change: impl FnOnce(&mut Settings)) {
        self.settings.update(change);
        let settings = self.settings.get_untracked();
        spawn_local(async move {
            match api::save_settings(self.window, &settings).await {
                Ok(()) => self.settings_saved.update(|times| *times += 1),
                Err(error) => self.report(error),
            }
        });
    }

    /// Whether the pages of a PDF are dark. What was chosen for the document comes first.
    pub fn has_dark_pages(self, view: &ViewState) -> bool {
        view.dark_pages.unwrap_or_else(|| {
            let app_is_dark = self.is_dark.get();
            self.settings.with(|settings| settings.views.pdf_pages.is_dark(app_is_dark))
        })
    }

    /// The space of the left island. `None` when the settings hide all of them.
    pub fn space(self) -> Option<SidebarPanel> {
        let wanted = self.session.with(|session| session.sidebar.panel);
        self.settings.with(|settings| settings.views.visible_space(wanted))
    }

    pub fn shows_thumbnails(self) -> bool {
        self.thumbnails.get().unwrap_or_else(|| self.settings.with(|settings| settings.views.show_thumbnails))
    }

    pub fn toggle_thumbnails(self) {
        self.thumbnails.set(Some(!untrack(|| self.shows_thumbnails())));
    }

    /// Makes everything that is open look as if it had just been opened.
    pub fn apply_defaults(self) {
        self.thumbnails.set(None);
        let settings = self.settings.get_untracked();
        let kind = if untrack(|| self.is_solo()) { WorkspaceKind::Solo } else { WorkspaceKind::Folder };
        self.session.update(|session| {
            session.apply_defaults(&settings.views, kind);
            for pane in session.tabs.iter_mut().flat_map(|tab| &mut tab.panes) {
                let ViewState { page, turns, .. } = pane.view;
                pane.view = ViewState { page, turns, ..ViewState::starting(&settings) };
            }
        });
    }
}
