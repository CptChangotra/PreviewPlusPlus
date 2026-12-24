//! Newer versions of the app.

use super::App;
use crate::api::{self, UpdateAction};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::APP_NAME,
    update::{AppUpdate, OpenAgain, Restart, UpdateStep},
};

impl App {
    /// The user wants to know, so there is always an answer.
    pub fn check_for_updates(self) {
        let asking = self.show("Looking for a newer version…".into(), false);
        spawn_local(async move {
            let answer = api::check_for_updates().await;
            if let Some(asking) = asking {
                self.dismiss(asking);
            }
            match answer {
                // The strip shows it.
                Ok(Some(_)) => {}
                Ok(None) => self.tell(format!("{APP_NAME} {} is the newest version.", env!("CARGO_PKG_VERSION"))),
                Err(error) => self.report(error),
            }
        });
    }

    pub fn update_app(self, action: UpdateAction) {
        spawn_local(async move {
            if let Err(error) = api::update(action).await {
                self.report(error);
            }
        });
    }

    /// The step an update has come to. The user has agreed to everything when the download began,
    /// so it goes on by itself, unless that would interrupt something.
    pub(super) fn update_changed(self, update: Option<AppUpdate>) {
        let step = |update: &Option<AppUpdate>| update.as_ref().map(|update| update.step.clone());
        let (before, now) = (self.update.with_untracked(step), step(&update));
        self.update.set(update);
        if untrack(|| self.reason_to_wait()).is_some() {
            return;
        }
        match (before, now) {
            (Some(UpdateStep::Downloading { .. }), Some(UpdateStep::Downloaded)) => {
                self.update_app(UpdateAction::Install);
            }
            (Some(UpdateStep::Installing), Some(UpdateStep::Installed)) => self.restart(),
            _ => {}
        }
    }

    /// Starts the version that has been installed.
    pub fn restart(self) {
        // The tabs of a folder come back by themselves, a file that was opened on its own does not.
        let alone = self.workspace.get_untracked().filter(|_| untrack(|| self.is_solo()));
        let path = self.session.with_untracked(|session| session.focused().map(|pane| pane.path.clone()));
        let path = path.filter(|path| !path.is_empty());
        let open = alone.zip(path).map(|(workspace, path)| OpenAgain { workspace, path });
        spawn_local(async move {
            if let Err(error) = api::restart(&Restart { open }).await {
                self.report(error);
            }
        });
    }

    /// Said by the version that has started after an update.
    pub(super) fn updated(self, from: &str, to: &str) {
        if from == to {
            self.fail(format!("The update did not work. This is still {APP_NAME} {to}."));
        } else {
            self.tell(format!("{APP_NAME} has been updated from {from} to {to}."));
        }
    }
}
