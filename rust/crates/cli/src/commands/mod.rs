//! One file per command.

pub mod annotations;
pub mod glance;
pub mod list;
pub mod new;
pub mod ocr;
pub mod read;
pub mod serve;

use library::{Folder, LibraryError};
use serde_json::Value;
use std::path::Path;

/// A file as the library sees it: a folder and a name inside it.
fn locate(file: &Path) -> anyhow::Result<(Folder, String)> {
    let real = file.canonicalize().map_err(LibraryError::from)?;
    if !real.is_file() {
        return Err(LibraryError::NotFound.into());
    }
    let folder = Folder::open(real.parent().unwrap_or(Path::new("/")))?;
    let name = folder.relative(&real).ok_or(LibraryError::NotFound)?;
    Ok((folder, name))
}

fn print(value: &Value) -> anyhow::Result<()> {
    println!("{}", serde_json::to_string_pretty(value)?);
    Ok(())
}
