//! The app behind the window, as a small web server.
//!
//! The same server runs in a container for browsers and inside the desktop app for its
//! own window. What differs between the two is described by [`Config`].
//!
//! * `access` decides who may talk to the server.
//! * `projects` keeps a folder, a link index and a file watcher per open workspace.
//! * `documents` holds what is expensive to recompute, and the undo history.
//! * `floating` knows what floats in windows of its own.
//! * `opening` finds the right window for a document, and `windows` knows which there are.
//! * `terminal` connects a shell with the window that shows it.
//! * `updates` looks for newer versions of the app.
//! * `routes` translates between HTTP and the crates that do the work.

mod access;
mod assets;
mod config;
mod documents;
mod error;
mod floating;
mod host;
pub mod instance;
mod opening;
mod projects;
mod routes;
mod state;
mod terminal;
mod trashed;
mod updates;
mod windows;

pub use access::Access;
pub use assets::text_of;
pub use config::Config;
pub use host::{Host, NoHost};
pub use state::{App, StartError};

use std::{future::Future, io, sync::Arc, time::Duration};
use tokio::{net::TcpListener, sync::oneshot};

/// How long requests may take to finish after `stop`. Open windows hold an event stream that never ends.
const GRACE: Duration = Duration::from_secs(2);

/// Serves requests until `stop` completes.
pub async fn serve(
    app: Arc<App>,
    listener: TcpListener,
    stop: impl Future<Output = ()> + Send + 'static,
) -> io::Result<()> {
    let (stopping, stopped) = oneshot::channel();
    let updates = updates::look_daily(app.clone());
    let server = axum::serve(listener, router(app)).with_graceful_shutdown(async {
        stop.await;
        let _ = stopping.send(());
    });
    let out_of_patience = async {
        if stopped.await.is_ok() {
            tokio::time::sleep(GRACE).await;
        } else {
            std::future::pending::<()>().await;
        }
    };
    tokio::select! {
        result = server => result,
        () = out_of_patience => Ok(()),
        () = updates => Ok(()),
    }
}

pub fn router(app: Arc<App>) -> axum::Router {
    routes::router(app)
}
