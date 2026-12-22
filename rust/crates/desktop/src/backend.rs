//! Runs the server next to the window.

use anyhow::Context;
use library::TrashCan;
use server::{Access, App, Config, Host, instance::Instance};
use std::{
    net::{Ipv4Addr, SocketAddr},
    path::PathBuf,
    sync::Arc,
    thread::JoinHandle,
};
use tokio::{net::TcpListener, sync::oneshot};
use uuid::Uuid;

pub struct Backend {
    data: PathBuf,
    port: u16,
    token: String,
    stop: oneshot::Sender<()>,
    thread: JoinHandle<()>,
}

impl Backend {
    /// Returns once requests are answered.
    pub fn start(data: PathBuf, paths: &[PathBuf], host: Arc<dyn Host>) -> anyhow::Result<Self> {
        let token = format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple());
        let app = Arc::new(App::new(Config {
            data: data.clone(),
            documents: None,
            trash: TrashCan::System,
            access: Access::Token(token.clone()),
            host,
        })?);
        for path in paths {
            if let Err(error) = app.open(path) {
                tracing::warn!("{}: {}", path.display(), error.message);
            }
        }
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
            if let Err(error) = runtime.block_on(server::serve(app, listener, stopped)) {
                tracing::error!("The server stopped: {error}");
            }
        });
        Ok(Self { data, port, token, stop, thread })
    }

    pub fn origin(&self) -> String {
        format!("http://127.0.0.1:{}", self.port)
    }

    /// Where the window starts. The server replaces the token with a cookie right away.
    pub fn entrance(&self) -> String {
        format!("{}/?token={}", self.origin(), self.token)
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

    #[test]
    fn serves_the_owner_of_the_token_and_cleans_up() {
        let data = tempfile::tempdir().unwrap();
        let backend = Backend::start(data.path().into(), &[], Arc::new(NoHost)).unwrap();
        let instance = Instance::find(data.path()).unwrap();
        assert_eq!(backend.entrance(), format!("http://127.0.0.1:{}/?token={}", instance.port, instance.token));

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
