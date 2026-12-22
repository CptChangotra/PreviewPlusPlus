//! Short messages at the edge of the window.

use super::{App, Screen};
use leptos::prelude::*;
use model::app::{ApiError, ErrorCode};
use std::time::Duration;
use uuid::Uuid;

const SHOWN_FOR: Duration = Duration::from_secs(7);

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

    pub fn dismiss(self, id: Uuid) {
        self.notices.update(|notices| notices.retain(|notice| notice.id != id));
    }

    fn show(self, text: String, is_error: bool) {
        // Saying the same thing twice helps nobody.
        if self.notices.with_untracked(|notices| notices.iter().any(|notice| notice.text == text)) {
            return;
        }
        let id = Uuid::new_v4();
        self.notices.update(|notices| notices.push(Notice { id, text, is_error }));
        set_timeout(move || self.dismiss(id), SHOWN_FOR);
    }
}
