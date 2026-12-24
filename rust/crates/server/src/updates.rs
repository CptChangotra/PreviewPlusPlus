//! Looks for newer versions once a day, and tells the windows about them.

use crate::{App, error::Result};
use library::{Folder, LibraryError};
use model::{event::ServerEvent, update::OpenAgain};
use std::{path::PathBuf, sync::Arc, thread, time::Duration};
use tokio::sync::oneshot;

/// The app may run for weeks, so starting it is not the only chance to look.
const LOOK_EVERY: Duration = Duration::from_secs(60 * 60);

/// Goes on for as long as the server does. The updater itself makes sure that it is once a day.
pub async fn look_daily(app: Arc<App>) {
    loop {
        let app = app.clone();
        thread::spawn(move || {
            if app.store.settings().is_ok_and(|settings| settings.check_for_updates) {
                app.config.updater.check_daily();
            }
        });
        tokio::time::sleep(LOOK_EVERY).await;
    }
}

/// Runs something that waits for the internet. Tokio's own threads would hold up closing the app
/// until there is an answer.
pub async fn detached<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> Option<T> {
    let (tell, answer) = oneshot::channel();
    thread::spawn(move || tell.send(work()));
    answer.await.ok()
}

impl App {
    /// Lets the first window say whether the update worked. `from` is the version before it.
    pub fn say_updated(&self, from: &str) {
        self.deliver(ServerEvent::Updated { from: from.into(), to: env!("CARGO_PKG_VERSION").into() });
    }

    /// Where a document is on the disk, for the app that starts next.
    pub(crate) fn locate_again(&self, OpenAgain { workspace, path }: &OpenAgain) -> Result<PathBuf> {
        let workspace = self.store.workspace(*workspace)?.ok_or(LibraryError::NotFound)?;
        Ok(Folder::open(&workspace.root)?.existing(path)?)
    }
}
