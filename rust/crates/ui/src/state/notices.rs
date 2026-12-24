//! Short messages at the edge of the window, one at a time (Swift: `showStatus` in WorkspaceSessionController.swift).

use super::{App, Screen};
use leptos::prelude::*;
use model::app::{ApiError, ErrorCode};
use std::time::Duration;
use uuid::Uuid;

const SHOWN_FOR: Duration = Duration::from_millis(2_800);
/// What went wrong takes longer to read.
const PROBLEM_SHOWN_FOR: Duration = Duration::from_secs(6);

#[derive(Clone, PartialEq, Eq)]
pub struct Notice {
    pub id: Uuid,
    pub text: String,
    pub is_error: bool,
}

impl App {
    pub fn tell(self, text: impl Into<String>) {
        self.show(text.into(), false);
    }

    pub fn fail(self, text: impl Into<String>) {
        self.show(text.into(), true);
    }

    /// Every failed request ends up here.
    pub fn report(self, error: ApiError) {
        if error.code == ErrorCode::NotSignedIn {
            self.screen.set(Screen::SignIn);
        } else {
            self.fail(error.message);
        }
    }

    pub(super) fn dismiss(self, id: Uuid) {
        self.notice.update(|notice| *notice = notice.take().filter(|notice| notice.id != id));
    }

    /// Returns what it takes to dismiss it early.
    pub(super) fn show(self, text: String, is_error: bool) -> Uuid {
        let id = Uuid::new_v4();
        self.notice.set(Some(Notice { id, text, is_error }));
        set_timeout(move || self.dismiss(id), if is_error { PROBLEM_SHOWN_FOR } else { SHOWN_FOR });
        id
    }
}
