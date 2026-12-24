//! Taking the tour (Swift: WorkspaceSessionController+Tutorial.swift).

use super::{App, Side};
use crate::{api, tour::Step};
use leptos::{prelude::*, task::spawn_local};
use model::{file::file_name, session::SidebarPanel, window::Start};

const LECTURE: &str = "Lecture - How Memory Works.pdf";
const NOTES: &str = "My Notes.md";
const PRACTICE: &str = "Practice";

impl App {
    /// Offers the tour in here if nothing is open, otherwise in a new window so that open
    /// documents stay where they are.
    pub fn offer_tour(self) {
        if self.session.with_untracked(|session| !session.tabs.is_empty()) {
            return self.open_window(Start::Tour);
        }
        self.stop_countdown();
        self.tour.set(Some(Step::Welcome));
    }

    /// Moves to the practice workspace and to the first step.
    pub fn start_tour(self) {
        spawn_local(async move {
            let practice = match api::practice().await {
                Ok(practice) => practice,
                Err(error) => return self.fail(format!("Could not make the practice files. {}", error.message)),
            };
            self.refresh_workspaces().await;
            self.enter(practice.id).await;
            if self.workspace.get_untracked() != Some(practice.id) {
                return;
            }
            self.open_island(Side::Left, true);
            self.session.update(|session| session.sidebar.panel = SidebarPanel::Files);
            for file in [LECTURE, NOTES, LECTURE] {
                self.open(file);
            }
            self.tour.set(Some(Step::Sidebar));
        });
    }

    pub fn move_tour(self, by: isize) {
        let has_terminal = self.capabilities.with_untracked(|capabilities| capabilities.terminal);
        self.tour.update(|step| *step = step.map(|step| step.neighbor(by, has_terminal)));
    }

    /// Whoever has seen or skipped it is not offered it again.
    pub fn end_tour(self) {
        self.tour.set(None);
        if self.settings.with_untracked(|settings| settings.tour_pending) {
            self.change_settings(|settings| settings.tour_pending = false);
        }
    }

    pub fn remove_practice(self) {
        self.end_tour();
        let place = untrack(|| self.current_workspace());
        if let Some(place) = place.filter(|place| file_name(&place.root) == PRACTICE) {
            self.remove_workspace(place.id);
        }
    }
}
