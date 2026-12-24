//! What speaks against starting the app again, or closing a window, right now.

use super::App;
use leptos::prelude::*;
use uuid::Uuid;

/// What would be lost, the worst last.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Stake {
    /// Something that takes a while would have to start again.
    Work,
    /// Words that are on their way to the disk.
    Words,
    /// Words that cannot be saved before the user has made a choice.
    Decision,
}

/// It counts until it is dropped.
#[must_use]
pub struct Hold {
    app: App,
    id: Uuid,
}

impl Drop for Hold {
    fn drop(&mut self) {
        let id = self.id;
        self.app.holds.try_update(|holds| holds.retain(|(known, ..)| *known != id));
    }
}

impl App {
    /// `reason` is a sentence for the user.
    pub fn hold(self, stake: Stake, reason: impl Into<String>) -> Hold {
        let id = Uuid::new_v4();
        self.holds.update(|holds| holds.push((id, stake, reason.into())));
        Hold { app: self, id }
    }

    /// Holds whenever there is a reason, until the component is gone.
    pub fn hold_while(self, reason: impl Fn() -> Option<(Stake, String)> + Send + Sync + 'static) {
        let reason = Memo::new(move |_| reason());
        let held = StoredValue::new_local(None);
        Effect::new(move || held.set_value(reason.get().map(|(stake, reason)| self.hold(stake, reason))));
    }

    /// Why the app should not start again now, if there is a reason.
    pub fn reason_to_wait(self) -> Option<String> {
        if self.overlay.with(Option::is_some) {
            return Some("A dialog is open.".into());
        }
        if let Some(command) = self.running_command() {
            return Some(format!("“{command}” is still running in the terminal."));
        }
        self.holds.with(|holds| holds.first().map(|(.., reason)| reason.clone()))
    }
}
