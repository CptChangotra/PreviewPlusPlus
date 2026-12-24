//! The few seconds in which a new window offers the workspaces
//! (Swift: WorkspaceSessionController+Startup.swift).

use super::App;
use crate::api;
use leptos::{prelude::*, task::spawn_local};
use model::workspace::{Workspace, WorkspaceKind};
use uuid::Uuid;

pub const SECONDS: u64 = 5;
/// As many as there are digits to choose with.
pub const MOST_BOOKS: usize = 9;

#[derive(Clone, Debug, PartialEq)]
pub struct Countdown {
    /// Tells one round from the next.
    pub round: Uuid,
    pub shows_books: bool,
    /// Set for files that were opened from outside: the Solo window that waits for them, and
    /// the workspaces they belong to.
    pub choice: Option<(Uuid, Vec<Uuid>)>,
}

impl App {
    /// Offers to go on where the user was the last time.
    pub(super) fn count_down(self) {
        let has_places = untrack(|| !self.folder_workspaces().is_empty() || !self.solo_groups().is_empty());
        if has_places {
            self.begin_round(false, None);
        }
    }

    /// Asks where to open files that came from outside. They wait in a Solo window.
    pub(super) fn offer_workspaces(self, solo: Uuid) {
        let files = self.workspaces.with_untracked(|all| {
            all.iter().find(|place| place.id == solo).map(|place| place.files.clone()).unwrap_or_default()
        });
        let homes = untrack(|| self.folder_workspaces()).into_iter().filter(|home| home.has_all(&files));
        let homes: Vec<Uuid> = homes.map(|home| home.id).collect();
        if homes.is_empty() { self.switch_to(solo) } else { self.begin_round(false, Some((solo, homes))) }
    }

    fn begin_round(self, shows_books: bool, choice: Option<(Uuid, Vec<Uuid>)>) {
        self.countdown.set(Some(Countdown { round: Uuid::new_v4(), shows_books, choice }));
        self.countdown_end.run(move || self.countdown_is_over());
    }

    /// Anything the user does ends it.
    pub(super) fn stop_countdown(self) {
        self.countdown_end.cancel();
        if self.countdown.with_untracked(Option::is_some) {
            self.countdown.set(None);
        }
    }

    fn countdown_is_over(self) {
        let Some(countdown) = self.countdown.get_untracked() else { return };
        let book = self.books().into_iter().next().filter(|_| countdown.shows_books);
        match (countdown.choice, book) {
            (None, Some(book)) => self.open_recent(book),
            (None, None) if !countdown.shows_books => match untrack(|| self.last_workspace()) {
                Some(last) => self.switch_to(last.id),
                None => self.stay_solo(),
            },
            _ => self.stay_solo(),
        }
    }

    pub fn toggle_startup_books(self) {
        let Some(countdown) = self.countdown.get_untracked().filter(|countdown| countdown.choice.is_none()) else {
            return;
        };
        self.begin_round(!countdown.shows_books, None);
    }

    /// The user has started something, so no workspace may open now.
    pub(super) fn leave_countdown(self) {
        if self.countdown.with_untracked(Option::is_some) {
            self.become_solo();
        }
    }

    /// The window goes on without a workspace.
    pub fn stay_solo(self) {
        let choice = self.countdown.get_untracked().and_then(|countdown| countdown.choice);
        self.become_solo();
        if let Some((solo, _)) = choice {
            self.switch_to(solo);
        }
        self.tell("Staying in Solo window");
    }

    /// Without a workspace, as after "Close Workspace".
    pub(super) fn become_solo(self) {
        self.stop_countdown();
        self.leave_place();
        self.is_solo_start.set(true);
        let views = self.settings.with_untracked(|settings| settings.views.clone());
        self.session.update(|session| session.apply_defaults(&views, WorkspaceKind::Solo));
    }

    /// Opens a workspace from the list, with the files that are waiting.
    pub fn choose_startup_workspace(self, home: Uuid) {
        let choice = self.countdown.get_untracked().and_then(|countdown| countdown.choice);
        self.stop_countdown();
        spawn_local(async move {
            let files = choice.and_then(|(solo, _)| {
                self.workspaces.with_untracked(|all| all.iter().find(|place| place.id == solo).cloned())
            });
            self.enter(home).await;
            if let Some(solo) = files {
                let place = untrack(|| self.current_workspace());
                for file in &solo.files {
                    self.open(&place.as_ref().map_or_else(|| file.clone(), |place| place.local(file)));
                }
                // Its files have found a place, so nobody needs it any more.
                let _ = api::remove_workspace(solo.id).await;
            }
        });
    }

    /// What the countdown opens.
    pub fn last_workspace(self) -> Option<Workspace> {
        let last = self.capabilities.with(|capabilities| capabilities.last_workspace);
        let known = self.folder_workspaces();
        known.iter().find(|workspace| Some(workspace.id) == last).or(known.first()).cloned()
    }

    /// 1–9, B and Esc. Returns whether the key meant something.
    pub fn startup_key(self, event: &web_sys::KeyboardEvent) -> bool {
        let Some(countdown) = self.countdown.get_untracked() else { return false };
        if event.ctrl_key() || event.alt_key() || event.meta_key() || self.overlay.with_untracked(Option::is_some) {
            return false;
        }
        let key = event.key();
        if let Some(number) = key.parse::<usize>().ok().filter(|number| (1..=9).contains(number)) {
            let book = || self.books().into_iter().nth(number - 1);
            let workspace = || untrack(|| self.folder_workspaces()).into_iter().nth(number - 1).map(|home| home.id);
            let is_offered = |home: &Uuid| countdown.choice.as_ref().is_none_or(|(_, homes)| homes.contains(home));
            if countdown.shows_books {
                book().into_iter().for_each(|book| self.open_recent(book));
            } else {
                workspace().filter(is_offered).into_iter().for_each(|home| self.choose_startup_workspace(home));
            }
            return true;
        }
        match key.as_str() {
            "Escape" => self.stay_solo(),
            "b" | "B" if countdown.choice.is_none() => self.toggle_startup_books(),
            _ => return false,
        }
        true
    }
}
