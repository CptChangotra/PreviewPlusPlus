use crate::arguments::Serve;
use anyhow::{Context, bail};
use library::TrashCan;
use model::app::APP_NAME;
use server::{Access, App, Config, NoHost};
use std::sync::Arc;
use tokio::net::TcpListener;
use update::{Install, Updater};

#[tokio::main]
pub async fn run(options: Serve) -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .init();
    let password = options.password.filter(|password| !password.is_empty());
    let reachable_on = options.published_on.unwrap_or(options.address);
    let access = match password {
        Some(password) => Access::Password(password),
        None if reachable_on.is_loopback() => Access::Localhost,
        None => bail!(
            "Other computers could reach the app on {reachable_on}, and everyone on the network could read and \
             change your documents. Set PREVIEWPLUSPLUS_PASSWORD first."
        ),
    };
    let app = App::new(Config {
        trash: TrashCan::Folder(options.documents.join(".trash")),
        documents: Some(options.documents),
        updater: Arc::new(Updater::new(&options.data, Install::Server)),
        data: options.data,
        access,
        host: Arc::new(NoHost::default()),
    })?;
    let listener = TcpListener::bind((options.address, options.port))
        .await
        .with_context(|| format!("Port {} cannot be used", options.port))?;
    match options.published_on {
        // The port outside the container may be another one, which only Docker knows.
        Some(_) => println!("{APP_NAME} is ready."),
        None => println!("{APP_NAME} is ready at http://localhost:{}", options.port),
    }
    server::serve(Arc::new(app), listener, stop_signal()).await?;
    Ok(())
}

/// Ctrl+C, or the signal `docker stop` sends.
async fn stop_signal() {
    #[cfg(unix)]
    {
        use tokio::signal::unix::{SignalKind, signal};
        if let Ok(mut terminate) = signal(SignalKind::terminate()) {
            tokio::select! {
                _ = tokio::signal::ctrl_c() => {}
                _ = terminate.recv() => {}
            }
            return;
        }
    }
    let _ = tokio::signal::ctrl_c().await;
}
