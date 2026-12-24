//! The desktop app.
//!
//! It is a window around the same server that runs in a container, so both look and work
//! alike. What only a desktop can do is added in here:
//!
//! * `backend` runs the server, on a port and with a token only this app knows.
//! * `handover` passes documents to the app when it is already running.
//! * `host` offers file dialogs and the file manager.
//! * `restart` starts the app again after an update.
//! * `window` shows the interface.

// Without this, Windows opens a console next to the app.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod backend;
mod handover;
mod host;
mod restart;
mod window;

use anyhow::Context;
use clap::Parser;
use model::app::{APP_ID, APP_NAME};
use std::path::PathBuf;

/// Reads and annotates PDFs, notes, books and pictures.
#[derive(Parser)]
#[command(name = "previewplusplus", version)]
struct Arguments {
    /// Documents or folders to open
    paths: Vec<PathBuf>,
    /// Folder for the app's own database and caches
    #[arg(long, env = "PREVIEWPLUSPLUS_DATA")]
    data: Option<PathBuf>,
    /// Used by the version before this one when it has installed this one, and by nobody else.
    #[arg(long, hide = true, value_name = "VERSION")]
    updated_from: Option<String>,
}

fn main() {
    let filter = tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "warn".into());
    tracing_subscriber::fmt().with_env_filter(filter).init();
    if let Err(error) = run(Arguments::parse()) {
        // Started from a menu, nobody would see a message in the terminal.
        eprintln!("{error:#}");
        let dialog = rfd::MessageDialog::new().set_level(rfd::MessageLevel::Error);
        dialog.set_title(APP_NAME).set_description(format!("{error:#}")).show();
        std::process::exit(1);
    }
}

fn run(arguments: Arguments) -> anyhow::Result<()> {
    if arguments.updated_from.is_some() {
        restart::wait_for_predecessor();
    }
    let data = match arguments.data {
        Some(data) => data,
        None => dirs::data_dir().context("There is no folder for app data on this system")?.join(APP_ID),
    };
    // Relative paths mean nothing to an app that was started somewhere else.
    let paths: Vec<PathBuf> = arguments.paths.iter().map(|path| path.canonicalize().unwrap_or(path.clone())).collect();
    if handover::to_running_app(&data, &paths) {
        return Ok(());
    }
    window::run(data, paths, arguments.updated_from)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Versions that people have installed today will start versions that do not exist yet, in
    /// exactly this way. If this has to change, they can never restart after an update.
    #[test]
    fn older_versions_can_start_this_one() {
        let line = ["previewplusplus", "--updated-from", "0.2.0", "--data", "/data", "/docs/a.pdf"];
        let arguments = Arguments::try_parse_from(line).unwrap();
        assert_eq!(arguments.updated_from.as_deref(), Some("0.2.0"));
        assert_eq!(arguments.data, Some("/data".into()));
        assert_eq!(arguments.paths, [PathBuf::from("/docs/a.pdf")]);
    }

    /// This is how the version before finds out whether the installation worked.
    #[test]
    fn says_its_version() {
        let expected = format!("previewplusplus {}\n", env!("CARGO_PKG_VERSION"));
        assert_eq!(<Arguments as clap::CommandFactory>::command().render_version(), expected);
    }
}
