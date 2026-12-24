//! Closing the window, or going elsewhere in it, without losing anything
//! (Swift: `windowShouldClose` and `flushAutosaves`).

use super::{App, Question, holds::Stake};
use crate::{api, browser};
use leptos::{prelude::*, task::spawn_local};
use std::{sync::Arc, time::Duration};

/// How long to wait for the last changes to be saved, in steps of a twentieth of a second.
const STEPS: usize = 100;

impl App {
    /// A browser asks its user by itself. The desktop asks the page with an event that only looks
    /// like the browser's, and closes the window when the page agrees.
    pub(super) fn listen_for_goodbye(self) {
        let handle = window_event_listener(leptos::ev::beforeunload, move |event| {
            self.save_session_now();
            if !event.is_trusted() && self.stake().is_some() {
                event.prevent_default();
                self.leave();
            }
        });
        on_cleanup(move || handle.remove());
    }

    /// What leaving would cost right now.
    fn stake(self) -> Option<(Stake, String)> {
        self.holds.with_untracked(|holds| holds.iter().map(|(_, stake, reason)| (*stake, reason.clone())).max())
    }

    /// "Close Window"
    pub fn close_window(self) {
        self.save_session_now();
        self.leave();
    }

    /// Closes the window as soon as everything is saved. Asks if that does not happen.
    fn leave(self) {
        spawn_local(async move {
            if let Some(reason) = self.wait_until_saved().await {
                return self.ask(Question {
                    text: format!("{reason} Closing the window now loses that."),
                    cancelled: Some(Arc::new(move |()| self.answer_goodbye(false))),
                    ..Question::new("Close this window?", "Close Anyway", move || self.answer_goodbye(true))
                });
            }
            self.answer_goodbye(true);
        });
    }

    fn answer_goodbye(self, may_close: bool) {
        if !self.capabilities.with_untracked(|capabilities| capabilities.native_dialogs) {
            if may_close {
                browser::close_tab();
            }
            return;
        }
        spawn_local(async move {
            if let Err(error) = api::may_close(self.window, may_close).await {
                self.report(error);
            }
        });
    }

    /// Returns what is still in the way after a while.
    async fn wait_until_saved(self) -> Option<String> {
        for _ in 0..STEPS {
            match self.stake() {
                None => return None,
                // Waiting does not help.
                Some((Stake::Decision, reason)) => return Some(reason),
                Some(_) => browser::pause(Duration::from_millis(50)).await,
            }
        }
        self.stake().map(|(_, reason)| reason)
    }

    /// Whether the window can show something else now. If not, it says why.
    pub(super) fn may_move_on(self) -> bool {
        match self.stake() {
            Some((Stake::Decision, reason)) => {
                self.fail(reason);
                false
            }
            // Everything else goes on without its view.
            _ => true,
        }
    }
}
