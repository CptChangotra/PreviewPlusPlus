//! What speaks against starting the app again right now.

use super::App;
use leptos::prelude::*;
use uuid::Uuid;

/// Something that a restart would interrupt or lose. It counts until it is dropped.
#[must_use]
pub struct Hold {
    app: App,
    id: Uuid,
}

impl Drop for Hold {
    fn drop(&mut self) {
        let id = self.id;
        self.app.holds.try_update(|holds| holds.retain(|(known, _)| *known != id));
    }
}

impl App {
    /// `reason` is a sentence for the user.
    pub fn hold(self, reason: impl Into<String>) -> Hold {
        let id = Uuid::new_v4();
        self.holds.update(|holds| holds.push((id, reason.into())));
        Hold { app: self, id }
    }

    /// Holds whenever there is a reason, until the component is gone.
    pub fn hold_while(self, reason: impl Fn() -> Option<String> + Send + Sync + 'static) {
        let reason = Memo::new(move |_| reason());
        let held = StoredValue::new_local(None);
        Effect::new(move || held.set_value(reason.get().map(|reason| self.hold(reason))));
    }

    /// Why the app should not start again now, if there is a reason.
    pub fn reason_to_wait(self) -> Option<String> {
        if self.overlay.with(Option::is_some) {
            return Some("A dialog is open.".into());
        }
        self.holds.with(|holds| holds.first().map(|(_, reason)| reason.clone()))
    }
}
