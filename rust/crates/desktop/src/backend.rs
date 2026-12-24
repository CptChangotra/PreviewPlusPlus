//! Runs the server next to the window.

use anyhow::Context;
use library::TrashCan;
use model::window::Start;
use server::{Access, App, Config, Host, instance::Instance};
use std::{
    net::{Ipv4Addr, SocketAddr},
    path::PathBuf,
    sync::Arc,
    thread::JoinHandle,
};
use tokio::{net::TcpListener, sync::oneshot};
use update::Updater;
use uuid::Uuid;

pub struct Backend {
    pub app: Arc<App>,
    data: PathBuf,
    port: u16,
    token: String,
    stop: oneshot::Sender<()>,
    thread: JoinHandle<()>,
}

impl Backend {
    /// Returns once requests are answered. `prepare` decides what the first windows show.
    pub fn start(
        data: PathBuf,
        host: Arc<dyn Host>,
        updater: Updater,
        prepare: impl FnOnce(&App),
    ) -> anyhow::Result<Self> {
        let token = format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple());
        let app = Arc::new(App::new(Config {
            data: data.clone(),
            documents: None,
            trash: TrashCan::System,
            access: Access::Token(token.clone()),
            host,
            updater: Arc::new(updater),
        })?);
        prepare(&app);
        let serving = app.clone();
        let runtime = tokio::runtime::Runtime::new()?;
        // Port 0 lets the system pick a free one.
        let listener = runtime
            .block_on(TcpListener::bind(SocketAddr::from((Ipv4Addr::LOCALHOST, 0))))
            .context("The app cannot talk to itself, because no local port is free")?;
        let port = listener.local_addr()?.port();
        Instance { port, token: token.clone() }.publish(&data)?;
        let (stop, stopped) = oneshot::channel();
        let thread = std::thread::spawn(move || {
            let stopped = async { drop(stopped.await) };
            if let Err(error) = runtime.block_on(server::serve(serving, listener, stopped)) {
                tracing::error!("The server stopped: {error}");
            }
        });
        Ok(Self { app, data, port, token, stop, thread })
    }

    pub fn origin(&self) -> String {
        format!("http://127.0.0.1:{}", self.port)
    }

    /// Where a window starts. The server replaces the token with a cookie right away.
    pub fn entrance(&self, window: Uuid, start: Start) -> String {
        format!("{}/?token={}&window={window}&{}", self.origin(), self.token, start.query())
    }

    /// Lets running requests finish, so that no file is left half written.
    pub fn stop(self) {
        Instance::withdraw(&self.data);
        let _ = self.stop.send(());
        let _ = self.thread.join();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use server::NoHost;
    use update::{Install, Source, UpdateError};

    /// No test may depend on the internet.
    struct Offline;

    impl Source for Offline {
        fn releases(&self) -> update::Result<String> {
            Err(UpdateError::Unreachable)
        }
        fn open(&self, _: &str, _: u64) -> update::Result<update::Incoming> {
            Err(UpdateError::Unreachable)
        }
    }

    #[test]
    fn serves_the_owner_of_the_token_and_cleans_up() {
        let data = tempfile::tempdir().unwrap();
        let updater = Updater::with_source(data.path(), Install::Source, Offline);
        let backend = Backend::start(data.path().into(), Arc::new(NoHost::default()), updater, |_| {}).unwrap();
        let instance = Instance::find(data.path()).unwrap();
        let (window, place) = (Uuid::new_v4(), Uuid::new_v4());
        let expected = format!("/?token={}&window={window}&place={place}", instance.token);
        assert!(backend.entrance(window, Start::Place(place)).ends_with(&expected));

        let status = |token: &str| {
            let request = ureq::get(format!("{}/api/workspaces", backend.origin()));
            match request.header("Authorization", format!("Bearer {token}")).call() {
                Ok(answer) => answer.status().as_u16(),
                Err(ureq::Error::StatusCode(status)) => status,
                Err(error) => panic!("{error}"),
            }
        };
        assert_eq!((status(&instance.token), status("guess")), (200, 401));
        backend.stop();
        assert!(Instance::find(data.path()).is_none());
    }
}
