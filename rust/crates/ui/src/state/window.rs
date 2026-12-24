//! This window among the others (Swift: AppCoordinator+Windows.swift, AppCoordinator+Restore.swift).
//!
//! A window belongs to the desktop app, or is a tab of a browser. Its address says what it
//! shows, so that loading the page again leads back there.

use super::App;
use crate::{api, browser};
use leptos::{prelude::*, task::spawn_local};
use model::window::Start;
use uuid::Uuid;

/// Who this window is, and what it was opened for.
pub(super) fn from_address() -> (Uuid, Start) {
    let query = window().location().search().unwrap_or_default();
    let id = query.trim_start_matches('?').split('&').find_map(|part| part.strip_prefix("window="));
    let start = Start::parse(&query);
    match start {
        Start::Floating(id) => (id, start),
        _ => (id.and_then(|id| id.parse().ok()).unwrap_or_else(Uuid::new_v4), start),
    }
}

impl App {
    /// Whether this is a window of the desktop app.
    pub fn is_desktop(self) -> bool {
        self.capabilities.with(|capabilities| capabilities.native_dialogs)
    }

    /// Keeps the address and the server up to date about what is shown here.
    pub(super) fn keep_window_known(self) {
        Effect::new(move || {
            self.workspace.track();
            self.is_solo_start.track();
            if self.screen.get() == super::Screen::Ready {
                self.tell_window();
            }
        });
        // The one that was used last is the one in front.
        browser::on_focus(move || {
            if self.screen.get_untracked() == super::Screen::Ready {
                self.tell_window();
            }
        });
    }

    fn tell_window(self) {
        let place = self.workspace.get_untracked();
        let start = match place {
            Some(place) => Start::Place(place),
            None if self.is_solo_start.get_untracked() => Start::Solo,
            None => Start::Welcome,
        };
        // A browser's tab gets another id when it is copied, so its id is not in the address.
        let id = self.is_desktop_now().then(|| format!("window={}", self.window));
        let parts: Vec<String> = id.into_iter().chain(Some(start.query()).filter(|query| !query.is_empty())).collect();
        browser::set_address(&if parts.is_empty() { "/".to_owned() } else { format!("/?{}", parts.join("&")) });
        spawn_local(async move {
            // Without an answer the server is gone, which every other request reports.
            let _ = api::window_shows(self.window, place).await;
        });
    }

    fn is_desktop_now(self) -> bool {
        self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs)
    }

    pub fn open_window(self, start: Start) {
        if !self.is_desktop_now() {
            return browser::open_tab(&format!("/?{}", start.query()));
        }
        spawn_local(async move {
            if let Err(error) = api::open_window(start).await {
                self.report(error);
            }
        });
    }

    /// Shows a workspace or group in a window of its own.
    pub fn open_place_in_window(self, place: Uuid) {
        if !self.is_desktop_now() {
            return self.open_window(Start::Place(place));
        }
        spawn_local(async move {
            if let Err(error) = api::open_another_window(place).await {
                self.report(error);
            }
        });
    }

    pub(super) async fn refresh_closed_window(self) {
        if let Ok(closed) = api::last_closed_window().await {
            self.closed_window.set(closed);
        }
    }

    /// Whether the last thing that was closed is a window, and not a tab in here.
    pub fn reopens_window(self) -> bool {
        let has_tab = self.session.with(|session| !session.closed_tabs.is_empty());
        let tab_closed = self.tab_closed.get();
        self.closed_window.with(|closed| closed.as_ref().is_some_and(|closed| !has_tab || closed.closed > tab_closed))
    }

    pub fn reopen_closed(self) {
        if !untrack(|| self.reopens_window()) {
            return self.session.update(model::session::Session::reopen);
        }
        let Some(closed) = self.closed_window.get_untracked() else { return };
        // An untouched window takes it in.
        if self.workspace.get_untracked().is_none() {
            self.switch_to(closed.place);
        } else {
            self.open_window(Start::Place(closed.place));
        }
    }

    /// Notes when a tab was closed, to know what was closed last.
    pub(super) fn keep_tab_closings(self) {
        Effect::new(move |known: Option<(Option<Uuid>, usize)>| {
            let place = self.workspace.get();
            let count = self.session.with(|session| session.closed_tabs.len());
            if known.is_some_and(|(before, closed)| before == place && closed < count) {
                self.tab_closed.set(browser::now());
            }
            (place, count)
        });
    }
}
