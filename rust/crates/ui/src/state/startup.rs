use super::window;
use super::{
    App, FloatingDocuments, Overlay, Terminals, countdown, fonts::Fonts, islands::Islands, signatures::Signatures,
};
use crate::{
    api,
    browser::{self, Debounce},
    commands,
    steering::Steering,
};
use futures_util::StreamExt;
use gloo_net::eventsource::futures::EventSource;
use leptos::{prelude::*, task::spawn_local};
use model::{event::ServerEvent, session::Session, settings::Theme, window::Start, workspace::WorkspaceKind};
use uuid::Uuid;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Screen {
    Starting,
    SignIn,
    Ready,
}

impl App {
    pub fn start() -> Self {
        let settings = RwSignal::new(Default::default());
        let system_is_dark = browser::prefers_dark();
        let (window, start) = window::from_address();
        let app = Self {
            window,
            start,
            screen: RwSignal::new(Screen::Starting),
            capabilities: RwSignal::new(Default::default()),
            settings,
            settings_saved: RwSignal::new(0),
            workspaces: RwSignal::new(Vec::new()),
            workspace: RwSignal::new(None),
            is_solo_start: RwSignal::new(false),
            countdown: RwSignal::new(None),
            tour: RwSignal::new(None),
            countdown_end: Debounce::new(countdown::SECONDS * 1000),
            recents: RwSignal::new(Vec::new()),
            closed_window: RwSignal::new(None),
            tab_closed: RwSignal::new(0),
            session: RwSignal::new(Default::default()),
            tree: RwSignal::new(Vec::new()),
            changed: RwSignal::new(Vec::new()),
            draft: RwSignal::new(None),
            overlay: RwSignal::new(None),
            switcher: RwSignal::new(None),
            recent_panes: StoredValue::default(),
            back_to_settings: StoredValue::new(false),
            settings_tab: RwSignal::new(Default::default()),
            notice: RwSignal::new(None),
            update: RwSignal::new(None),
            holds: RwSignal::new(Vec::new()),
            jump: RwSignal::new(None),
            find_query: RwSignal::default(),
            find_options: RwSignal::default(),
            ink_color: RwSignal::default(),
            text_box_style: RwSignal::new(None),
            fonts: Fonts::new(),
            signatures: Signatures::new(),
            documents: RwSignal::new(Default::default()),
            histories: RwSignal::new(Default::default()),
            thumbnails: RwSignal::new(None),
            is_dark: Signal::derive(move || {
                match settings.with(|settings: &model::settings::Settings| settings.theme) {
                    Theme::System => system_is_dark.get(),
                    Theme::Light => false,
                    Theme::Dark => true,
                }
            }),
            frame: browser::frame(),
            islands: Islands::new(),
            carried: browser::carried_files(),
            canvas_width: RwSignal::new(0.0),
            last_split: RwSignal::new(None),
            window_size: browser::window_size(),
            terminals: Terminals::new(),
            steering: Steering::new(),
            trashings: RwSignal::new(Vec::new()),
            chosen: RwSignal::default(),
            floating: FloatingDocuments::new(),
            asking: RwSignal::new(Default::default()),
            saved_session: StoredValue::new(None),
            session_save: Debounce::new(400),
        };
        // A document that floats leaves no traces.
        if !app.is_floating() {
            app.keep_session_saved();
            app.keep_last_split();
            app.keep_recent_panes();
            app.keep_recents();
            app.keep_tab_closings();
            app.keep_window_known();
            app.keep_islands_down();
        }
        app.listen_for_goodbye();
        commands::listen(app);
        app.load();
        app
    }

    /// Fetches everything the first screen needs. Also runs after signing in.
    pub fn load(self) {
        spawn_local(async move {
            let loaded = futures_util::try_join!(api::capabilities(), api::settings(), api::workspaces());
            let (capabilities, settings, workspaces) = match loaded {
                Ok(loaded) => loaded,
                Err(error) => return self.report(error),
            };
            self.capabilities.set(capabilities);
            // Nothing is open yet, but the islands are there already.
            self.session.set(Session::starting(&settings.views, WorkspaceKind::Folder));
            self.terminals.layout.set(settings.terminal);
            self.settings.set(settings);
            self.workspaces.set(workspaces);
            if let Start::Floating(id) = self.start {
                self.begin_floating(id).await;
                self.screen.set(Screen::Ready);
                return self.listen().await;
            }
            // What the window was opened for is there from the first moment. An empty window before it
            // would be drawn for nothing.
            if let Start::Place(id) = self.start
                && self.workspace.get_untracked().is_none()
                && self.is_known(id)
            {
                self.enter(id).await;
                if self.screen.get_untracked() == Screen::SignIn {
                    return;
                }
            }
            self.screen.set(Screen::Ready);
            futures_util::join!(self.refresh_recents(), self.refresh_closed_window());
            // After signing in again, the window goes on where it was.
            if self.workspace.get_untracked().is_none() {
                self.begin_window();
            }
            self.listen().await;
        });
    }

    fn is_known(self, id: Uuid) -> bool {
        self.workspaces.with_untracked(|all| all.iter().any(|place| place.id == id))
    }

    fn begin_window(self) {
        match self.start {
            Start::Choose(id) if self.is_known(id) => self.offer_workspaces(id),
            Start::Solo => self.become_solo(),
            // New users are shown around instead of an empty workspace.
            Start::Tour => self.offer_tour(),
            _ if self.settings.with_untracked(|settings| settings.tour_pending) => self.offer_tour(),
            _ if self.settings.with_untracked(|settings| settings.offer_workspaces) => self.count_down(),
            _ => self.become_solo(),
        }
    }

    pub(super) async fn refresh_workspaces(self) {
        if let Ok(workspaces) = api::workspaces().await {
            self.workspaces.set(workspaces);
        }
    }

    /// Another window may have deleted what this one shows, or put a file on its list.
    async fn workspaces_changed(self) {
        let files = |app: Self| untrack(|| app.current_workspace()).map(|place| place.files);
        let before = files(self);
        self.refresh_workspaces().await;
        let is_open = self.workspace.get_untracked().is_some();
        match files(self) {
            None if is_open && self.is_floating() => self.close_floating(),
            None if is_open => self.become_solo(),
            now if now != before => self.refresh_tree().await,
            _ => {}
        }
    }

    /// The tabs follow a file that someone has renamed or moved.
    async fn file_moved(self, from: &str, to: &str) {
        self.refresh_workspaces().await;
        if let Some(place) = untrack(|| self.current_workspace()) {
            let (from, to) = (place.local(from), place.local(to));
            let mut session = self.session.get_untracked();
            session.renamed(&from, &to);
            if self.session.with_untracked(|known| *known != session) {
                self.session.set(session);
            }
            self.histories.update_untracked(|all| all.values_mut().for_each(|history| history.renamed(&from, &to)));
            self.refresh_tree().await;
        }
    }

    /// Reacts to what happens outside this window.
    async fn listen(self) {
        let Ok(mut source) = EventSource::new(&format!("/api/events?window={}", self.window)) else { return };
        let Ok(mut messages) = source.subscribe("message") else { return };
        while let Some(message) = messages.next().await {
            // The browser reconnects by itself after an error.
            let Ok((_, message)) = message else { continue };
            let text = message.data().as_string().unwrap_or_default();
            match serde_json::from_str(&text) {
                Ok(ServerEvent::FilesChanged { workspace, paths })
                    if self.workspace.get_untracked() == Some(workspace) =>
                {
                    self.changed.set(paths);
                    self.refresh_tree().await;
                }
                Ok(ServerEvent::FileMoved { from, to }) => self.file_moved(&from, &to).await,
                Ok(ServerEvent::Show { window, place }) if window == self.window => {
                    self.refresh_workspaces().await;
                    self.stop_countdown();
                    self.enter(place).await;
                }
                Ok(ServerEvent::NewPdf { window, folder, name })
                    if window.is_none_or(|window| window == self.window) =>
                {
                    self.leave_countdown();
                    self.show_overlay(Overlay::NewDocument { pdf_in: Some((folder, name)) });
                }
                Ok(ServerEvent::Problem { message }) => self.fail(message),
                Ok(ServerEvent::FloatingChanged { all }) => self.floating_changed(all),
                Ok(ServerEvent::Follow { window, place, followed }) if window == self.window => {
                    self.follow_floating(place, followed).await;
                }
                Ok(ServerEvent::WorkspacesChanged) => self.workspaces_changed().await,
                Ok(ServerEvent::ClosedWindowsChanged) => self.refresh_closed_window().await,
                Ok(ServerEvent::SettingsChanged { window }) if window != self.window => {
                    if let Ok(settings) = api::settings().await {
                        self.settings.set(settings);
                        self.settings_saved.update(|times| *times += 1);
                    }
                }
                Ok(ServerEvent::UpdateChanged { update }) => self.update_changed(update),
                Ok(ServerEvent::Updated { from, to }) => self.updated(&from, &to),
                _ => {}
            }
        }
    }
}
