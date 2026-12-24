//! What the whole window shares.

mod documents;
mod files;
mod holds;
mod notices;
mod overlay;
mod startup;
mod updates;
mod workspace;

pub use documents::Jump;
pub use notices::Notice;
pub use overlay::{Answer, Overlay, Prompt, Question};
pub use startup::Screen;

use crate::{
    api::{self, Project},
    browser::Debounce,
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::Capabilities, file::FileNode, session::Session, settings::Settings, update::AppUpdate, workspace::Workspace,
};
use uuid::Uuid;

/// Handles to the shared state. Copying one is free and always refers to the same window.
///
/// The methods are spread over the files of this module, by topic.
#[derive(Clone, Copy)]
pub struct App {
    pub screen: RwSignal<Screen>,
    pub capabilities: RwSignal<Capabilities>,
    pub settings: RwSignal<Settings>,
    pub workspaces: RwSignal<Vec<Workspace>>,
    /// The open workspace.
    pub workspace: RwSignal<Option<Uuid>>,
    /// Its tabs.
    pub session: RwSignal<Session>,
    /// Its files.
    pub tree: RwSignal<Vec<FileNode>>,
    /// The most recent batch of files that changed on disk, by whatever program.
    pub changed: RwSignal<Vec<String>>,
    pub overlay: RwSignal<Option<Overlay>>,
    pub notices: RwSignal<Vec<Notice>>,
    /// A newer version of the app, while there is something to say about it.
    pub update: RwSignal<Option<AppUpdate>>,
    /// Why the app should not be restarted right now.
    holds: RwSignal<Vec<(Uuid, String)>>,
    /// A place some pane should scroll to.
    pub jump: RwSignal<Option<(Uuid, Jump)>>,
    /// The tag whose uses the details sidebar lists.
    pub tag: RwSignal<Option<String>>,
    pub is_dark: Signal<bool>,
    /// The session as the server knows it. `None` while loading, so that nothing is saved over it.
    saved_session: StoredValue<Option<Session>>,
    session_save: Debounce,
}

pub fn use_app() -> App {
    expect_context()
}

impl App {
    /// The routes of the open workspace.
    pub fn project(self) -> Option<Project> {
        self.workspace.get_untracked().map(Project)
    }

    pub fn change_settings(self, change: impl FnOnce(&mut Settings)) {
        self.settings.update(change);
        let settings = self.settings.get_untracked();
        spawn_local(async move {
            if let Err(error) = api::save_settings(&settings).await {
                self.report(error);
            }
        });
    }
}
