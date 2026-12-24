//! What the whole window shares.

mod answers;
mod chosen;
mod clipboard;
mod closing;
mod countdown;
mod creating;
mod documents;
mod drafts;
mod dropped;
mod files;
mod floating;
mod fonts;
mod frame;
mod groups;
mod holds;
mod islands;
mod leaving;
mod notices;
mod open_documents;
mod outside;
mod overlay;
mod places;
mod preferences;
mod recents;
mod signatures;
mod splits;
mod startup;
mod switcher;
mod terminals;
mod tour;
mod trash;
mod updates;
mod window;
mod workspace;

pub use answers::use_answers;
pub use countdown::{Countdown, MOST_BOOKS, SECONDS};
pub use creating::GROUP_NEEDS_TABS;
pub use documents::Jump;
pub use drafts::Draft;
pub use floating::FloatingDocuments;
pub use fonts::Fonts;
pub use holds::Stake;
pub use islands::Side;
pub use notices::Notice;
pub use open_documents::OpenDocument;
pub use overlay::{Answer, Overlay, Question, SettingsTab};
pub use startup::Screen;
pub use switcher::Switcher;
pub use terminals::Terminals;
pub use workspace::delete_workspace_question;

use crate::{
    api::Project,
    ask::Asking,
    browser::{Debounce, Frame},
    steering::Steering,
    tour::Step,
};
use chosen::Chosen;
use islands::Islands;
use leptos::prelude::*;
use model::{
    app::Capabilities,
    file::FileNode,
    pdf::{InkColor, TextBoxStyle},
    recent::Recent,
    search::FindOptions,
    session::{History, Session},
    settings::Settings,
    update::AppUpdate,
    window::{ClosedWindow, Start},
    workspace::Workspace,
};
use open_documents::OpenDocuments;
use signatures::Signatures;
use std::collections::HashMap;
use trash::Trashing;
use uuid::Uuid;

/// Handles to the shared state. Copying one is free and always refers to the same window.
///
/// The methods are spread over the files of this module, by topic.
#[derive(Clone, Copy)]
pub struct App {
    /// Tells this window from the others.
    window: Uuid,
    /// What it was opened for.
    start: Start,
    pub screen: RwSignal<Screen>,
    pub capabilities: RwSignal<Capabilities>,
    pub settings: RwSignal<Settings>,
    /// How often settings have been saved. The server renders notes as the saved ones say.
    pub settings_saved: RwSignal<u32>,
    pub workspaces: RwSignal<Vec<Workspace>>,
    /// The open workspace, group or Solo window. `None` while nothing is open.
    pub workspace: RwSignal<Option<Uuid>>,
    /// Whether the user wants no workspace, although nothing is open yet.
    is_solo_start: RwSignal<bool>,
    /// The offer to go on where the user was the last time.
    pub countdown: RwSignal<Option<Countdown>>,
    /// The step of the tour this window is on.
    pub tour: RwSignal<Option<Step>>,
    countdown_end: Debounce,
    /// What was open last without a workspace, and the books.
    recents: RwSignal<Vec<Recent>>,
    /// The window that "Reopen Closed Window" would bring back.
    closed_window: RwSignal<Option<ClosedWindow>>,
    /// When a tab was closed in here, in seconds since 1970.
    tab_closed: RwSignal<i64>,
    /// Its tabs.
    pub session: RwSignal<Session>,
    /// Its files.
    pub tree: RwSignal<Vec<FileNode>>,
    /// The most recent batch of files that changed on disk, by whatever program.
    pub changed: RwSignal<Vec<String>>,
    /// The name being typed in the file tree.
    pub draft: RwSignal<Option<Draft>>,
    pub overlay: RwSignal<Option<Overlay>>,
    /// The tab switcher, while Ctrl is held down.
    pub switcher: RwSignal<Option<Switcher>>,
    /// The panes that had the focus, the last one first.
    recent_panes: StoredValue<Vec<Uuid>>,
    back_to_settings: StoredValue<bool>,
    pub settings_tab: RwSignal<SettingsTab>,
    pub notice: RwSignal<Option<Notice>>,
    /// A newer version of the app, while there is something to say about it.
    pub update: RwSignal<Option<AppUpdate>>,
    /// Why the app should not be restarted right now.
    holds: RwSignal<Vec<(Uuid, Stake, String)>>,
    /// A place some pane should scroll to.
    pub jump: RwSignal<Option<(Uuid, Jump)>>,
    /// What the find bars look for, and how all searches compare.
    pub find_query: RwSignal<String>,
    pub find_options: RwSignal<FindOptions>,
    /// What is marked, drawn or written next has this colour, in every document.
    pub ink_color: RwSignal<InkColor>,
    /// The next text box looks like this, if not like the settings say.
    pub text_box_style: RwSignal<Option<TextBoxStyle>>,
    pub fonts: Fonts,
    signatures: Signatures,
    /// The documents on screen.
    documents: RwSignal<OpenDocuments>,
    /// Where each pane has been.
    histories: RwSignal<HashMap<Uuid, History>>,
    /// Whether the pages stand beside the PDF, if not as the settings say.
    thumbnails: RwSignal<Option<bool>>,
    pub is_dark: Signal<bool>,
    /// Whether the window fills the screen.
    frame: Signal<Frame>,
    islands: Islands,
    /// Where the files lie that were dragged over the window last.
    carried: Signal<Vec<String>>,
    /// How much room the documents have from left to right.
    pub canvas_width: RwSignal<f64>,
    last_split: RwSignal<Option<Uuid>>,
    /// Its width and height.
    pub window_size: Signal<(f64, f64)>,
    pub terminals: Terminals,
    /// Vim's keys outside of texts.
    pub steering: Steering,
    /// The files that are chosen in the left island.
    pub chosen: RwSignal<Chosen>,
    /// What went to the trash and can come back.
    trashings: RwSignal<Vec<Trashing>>,
    floating: FloatingDocuments,
    /// The question that is being prepared.
    pub asking: RwSignal<Asking>,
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
}
