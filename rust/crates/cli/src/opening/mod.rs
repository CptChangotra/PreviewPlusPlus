//! Everything that opens the desktop app, which is a program of its own so that servers and
//! scripts do not need a browser engine installed.

mod completion;
mod desktop;
mod request;

use crate::{commands, saved};
use anyhow::{anyhow, bail};
use library::LibraryError;
use model::{window::Wish, workspace::named};
use request::{NewKind, Request};
use std::{
    ffi::OsString,
    path::{Path, PathBuf},
};

const USAGE: &str = include_str!("usage.txt");

pub fn run(arguments: Vec<OsString>) -> anyhow::Result<()> {
    let first: Vec<_> = arguments.iter().filter_map(|argument| argument.to_str()).collect();
    match first[..] {
        ["--zsh-completion"] => {
            print!("{}", completion::FUNCTION);
            return Ok(());
        }
        ["--completion-candidates", kind] => {
            completion::candidates(kind).iter().for_each(|candidate| println!("{candidate}"));
            return Ok(());
        }
        _ => {}
    }
    let wish = match request::parse(arguments)? {
        Request::Help => {
            print!("{USAGE}");
            return Ok(());
        }
        Request::Version => {
            println!("ppp {}", env!("CARGO_PKG_VERSION"));
            return Ok(());
        }
        Request::App => Wish::Window,
        Request::Files(paths) => Wish::Files { paths: files(&paths)? },
        Request::Group { files: paths, workspace, temporary } => {
            let files = files(&paths)?;
            workspace.as_deref().map(must_exist).transpose()?;
            Wish::Group { files, workspace, temporary }
        }
        Request::Folder { path, temporary } => {
            let real = path.canonicalize().ok().filter(|path| path.is_dir());
            let real = real.ok_or_else(|| anyhow!("Directory not found: {}", path.display()))?;
            Wish::Folder { path: text(&real), temporary }
        }
        Request::Saved { id, new_window } => Wish::Place { id, new_window },
        Request::New { kind: NewKind::Markdown, name } => {
            Wish::Files { paths: vec![text(&commands::new::note(name.as_deref().unwrap_or("Untitled"))?)] }
        }
        Request::New { kind: NewKind::RichText, name } => {
            Wish::Files { paths: vec![text(&commands::new::rich_text(name.as_deref().unwrap_or("Untitled"))?)] }
        }
        Request::New { kind: NewKind::Pdf, name } => {
            Wish::NewPdf { folder: text(&std::env::current_dir()?), name: name.unwrap_or_default() }
        }
    };
    desktop::pass_on(&wish)
}

fn files(paths: &[PathBuf]) -> anyhow::Result<Vec<String>> {
    let file = |path: &PathBuf| {
        let real = path.canonicalize().map_err(|error| match error.kind() {
            std::io::ErrorKind::NotFound => anyhow!("File not found: {}", path.display()),
            _ => LibraryError::from(error).into(),
        })?;
        if real.is_dir() {
            bail!("'{}' is a directory. Use -w to open a directory as a workspace.", path.display());
        }
        Ok(text(&real))
    };
    paths.iter().map(file).collect()
}

/// The app would say so as well, but here the names to choose from can be shown.
fn must_exist(workspace: &str) -> anyhow::Result<()> {
    let known = saved::workspaces()?;
    if named(workspace, &known).is_some() {
        return Ok(());
    }
    let folders: Vec<_> = known.iter().filter(|place| place.has_folder() && place.has_name()).collect();
    let mut message = format!("Workspace '{workspace}' not found.");
    if folders.is_empty() {
        message += "\nNo workspaces exist yet. Create one with `ppp <dir> -w`.";
    } else {
        message += "\nAvailable workspaces:";
    }
    for place in folders {
        message += &format!("\n  - {} [{}]  {}", place.name, place.color.label(), place.root);
    }
    bail!(message)
}

fn text(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}
