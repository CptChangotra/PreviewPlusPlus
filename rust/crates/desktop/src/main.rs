//! The desktop app.
//!
//! It is a window around the same server that runs in a container, so both look and work
//! alike. What only a desktop can do is added in here:
//!
//! * `backend` runs the server, on a port and with a token only this app knows.
//! * `handover` passes documents to the app when it is already running.
//! * `host` offers file dialogs and the file manager.
//! * `window` shows the interface.

// Without this, Windows opens a console next to the app.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod backend;
mod handover;
mod host;
mod window;

use anyhow::Context;
use clap::Parser;
use model::app::{APP_ID, APP_NAME};
use std::path::PathBuf;

/// Reads and annotates PDFs, notes, books and pictures.
#[derive(Parser)]
#[command(version)]
struct Arguments {
    /// Documents or folders to open
    paths: Vec<PathBuf>,
    /// Folder for the app's own database and caches
    #[arg(long, env = "PREVIEWPLUSPLUS_DATA")]
    data: Option<PathBuf>,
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
    let data = match arguments.data {
        Some(data) => data,
        None => dirs::data_dir().context("There is no folder for app data on this system")?.join(APP_ID),
    };
    // Relative paths mean nothing to an app that was started somewhere else.
    let paths: Vec<PathBuf> = arguments.paths.iter().map(|path| path.canonicalize().unwrap_or(path.clone())).collect();
    if handover::to_running_app(&data, &paths) {
        return Ok(());
    }
    window::run(data, paths)
}
