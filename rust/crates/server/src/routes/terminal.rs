//! The terminal. Only the desktop app has one: whoever opens it can do everything its user can.

use super::{Shared, blocking};
use crate::{
    App,
    error::{AppError, Result},
    terminal,
};
use axum::{
    Json,
    extract::{Query, WebSocketUpgrade},
    response::Response,
};
use model::app::ErrorCode;
use serde::Deserialize;
use shell::Options;
use std::path::{Path, PathBuf};

#[derive(Deserialize)]
pub struct Start {
    /// A folder, or a file to start beside. Without it the shell starts in the user's own folder.
    #[serde(default)]
    at: String,
    columns: u16,
    rows: u16,
}

pub async fn open(app: Shared, Query(start): Query<Start>, upgrade: WebSocketUpgrade) -> Result<Response> {
    must_be_desktop(&app)?;
    let at = Path::new(&start.at);
    let folder = [Some(at), at.parent()].into_iter().flatten().find(|folder| folder.is_absolute() && folder.is_dir());
    let options = Options {
        directory: folder.map_or_else(|| home().unwrap_or_else(|| "/".into()), Path::to_owned),
        tools: tools(),
        columns: start.columns,
        rows: start.rows,
    };
    Ok(upgrade.on_upgrade(move |window| terminal::connect(window, options)))
}

#[derive(Deserialize)]
pub struct Name {
    /// As a program printed it. It may begin with `~`, and end in `:line`.
    name: String,
    /// Where the shell is.
    folder: PathBuf,
}

/// Finds the file behind a name in the output. Folders are shown in the file manager right away.
pub async fn follow(app: Shared, Json(Name { name, folder }): Json<Name>) -> Result<Json<Option<String>>> {
    must_be_desktop(&app)?;
    blocking(move || {
        let Some(path) = locate(&name, &folder) else { return Ok(Json(None)) };
        if path.is_dir() {
            app.config.host.reveal(&[path]);
            return Ok(Json(None));
        }
        Ok(Json(Some(path.to_string_lossy().into_owned())))
    })
    .await
}

fn must_be_desktop(app: &App) -> Result<()> {
    if app.config.host.is_available() {
        return Ok(());
    }
    Err(AppError::new(ErrorCode::Forbidden, "Only the desktop app has a terminal."))
}

fn locate(name: &str, folder: &Path) -> Option<PathBuf> {
    let name = match name.split_once(':') {
        // "a.rs:12:5"
        Some((file, line)) if line.chars().all(|c| c.is_ascii_digit() || c == ':') => file,
        _ => name,
    };
    let path = match name.strip_prefix('~') {
        Some(rest) if rest.is_empty() || rest.starts_with('/') => home()?.join(rest.trim_start_matches('/')),
        _ => folder.join(name),
    };
    path.canonicalize().ok()
}

fn home() -> Option<PathBuf> {
    std::env::home_dir().filter(|home| home.is_dir())
}

/// The folder with `ppp` in it, so that shells and coding agents can always call it.
fn tools() -> Option<PathBuf> {
    let folder = std::env::current_exe().ok()?.canonicalize().ok()?.parent()?.to_owned();
    folder.join(format!("ppp{}", std::env::consts::EXE_SUFFIX)).is_file().then_some(folder)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_in_the_output_lead_to_files() {
        let temp = tempfile::tempdir().unwrap();
        let folder = temp.path().canonicalize().unwrap();
        for name in ["part2", "a.rs"] {
            std::fs::write(folder.join(name), "").unwrap();
        }
        for (name, file) in [("part2", "part2"), ("part2:7", "part2"), ("a.rs:12:5", "a.rs"), ("./a.rs", "a.rs")] {
            assert_eq!(locate(name, &folder), Some(folder.join(file)), "{name}");
        }
        assert_eq!(locate(folder.join("a.rs:3").to_str().unwrap(), Path::new("/")), Some(folder.join("a.rs")));
        assert_eq!(locate("missing.rs", &folder), None);
        assert_eq!(locate("~", &folder), home().and_then(|home| home.canonicalize().ok()));
    }
}
