use super::App;
use crate::{
    api,
    browser::{self, Debounce},
    commands,
};
use futures_util::StreamExt;
use gloo_net::eventsource::futures::EventSource;
use leptos::{prelude::*, task::spawn_local};
use model::{event::ServerEvent, settings::Theme, workspace::WorkspaceKind};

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
        let app = Self {
            screen: RwSignal::new(Screen::Starting),
            capabilities: RwSignal::new(Default::default()),
            settings,
            workspaces: RwSignal::new(Vec::new()),
            workspace: RwSignal::new(None),
            session: RwSignal::new(Default::default()),
            tree: RwSignal::new(Vec::new()),
            changed: RwSignal::new(Vec::new()),
            overlay: RwSignal::new(None),
            notices: RwSignal::new(Vec::new()),
            update: RwSignal::new(None),
            holds: RwSignal::new(Vec::new()),
            jump: RwSignal::new(None),
            tag: RwSignal::new(None),
            is_dark: Signal::derive(move || {
                match settings.with(|settings: &model::settings::Settings| settings.theme) {
                    Theme::System => system_is_dark.get(),
                    Theme::Light => false,
                    Theme::Dark => true,
                }
            }),
            saved_session: StoredValue::new(None),
            session_save: Debounce::new(400),
        };
        app.keep_session_saved();
        browser::on_leave(move || {
            app.save_session_now();
            false
        });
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
            self.settings.set(settings);
            let last = capabilities.last_workspace;
            let folders = || workspaces.iter().filter(|workspace| workspace.kind == WorkspaceKind::Folder);
            let first = folders().find(|workspace| Some(workspace.id) == last).or(folders().next()).map(|w| w.id);
            self.workspaces.set(workspaces);
            self.screen.set(Screen::Ready);
            if let Some(first) = first {
                self.enter(first).await;
            }
            self.listen().await;
        });
    }

    async fn refresh_workspaces(self) {
        if let Ok(workspaces) = api::workspaces().await {
            self.workspaces.set(workspaces);
        }
    }

    /// Reacts to what happens outside this window.
    async fn listen(self) {
        let Ok(mut source) = EventSource::new("/api/events") else { return };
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
                Ok(ServerEvent::OpenDocument { workspace, path }) => {
                    if self.workspaces.with_untracked(|known| known.iter().all(|known| known.id != workspace)) {
                        self.refresh_workspaces().await;
                    }
                    self.enter(workspace).await;
                    if !path.is_empty() {
                        self.open(&path);
                    }
                }
                Ok(ServerEvent::WorkspacesChanged) => self.refresh_workspaces().await,
                Ok(ServerEvent::UpdateChanged { update }) => self.update_changed(update),
                Ok(ServerEvent::Updated { from, to }) => self.updated(&from, &to),
                _ => {}
            }
        }
    }
}
