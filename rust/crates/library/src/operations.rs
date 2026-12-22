//! Creating, renaming, moving and copying.

use crate::{Folder, LibraryError, Result, check_name, names::free_path, write_new};
use std::{
    fs,
    path::{Path, PathBuf},
};

pub fn create_folder(folder: &Folder, parent: &str, name: &str) -> Result<String> {
    let path = free_path(&folder.existing(parent)?, check_name(name)?);
    fs::create_dir(&path)?;
    relative(folder, &path)
}

/// Adds `extension` unless the name already ends in it.
pub fn create_file(folder: &Folder, parent: &str, name: &str, extension: &str, bytes: &[u8]) -> Result<String> {
    let name = check_name(name)?;
    let has_extension = name.to_lowercase().ends_with(&format!(".{extension}"));
    let name = if has_extension { name.to_owned() } else { format!("{name}.{extension}") };
    write_new(folder, parent, &name, bytes)
}

pub fn rename(folder: &Folder, path: &str, name: &str) -> Result<String> {
    let source = movable(folder, path)?;
    let mut name = check_name(name)?.to_owned();
    // Leaving the extension out means "keep it", not "make this file unreadable".
    if let (true, Some(extension)) = (source.is_file(), source.extension().and_then(|e| e.to_str()))
        && !name.to_lowercase().ends_with(&format!(".{}", extension.to_lowercase()))
    {
        name = format!("{name}.{extension}");
    }
    let target = source.with_file_name(name);
    // On a case-insensitive disk "Notes.md" already exists when renaming "notes.md".
    let same_file = target.canonicalize().is_ok_and(|existing| existing == source);
    if target.exists() && !same_file {
        return Err(LibraryError::AlreadyExists);
    }
    fs::rename(&source, &target)?;
    relative(folder, &target)
}

pub fn move_to(folder: &Folder, path: &str, destination: &str) -> Result<String> {
    let source = movable(folder, path)?;
    let destination = folder.existing(destination)?;
    if destination.starts_with(&source) {
        return Err(LibraryError::IntoItself);
    }
    if source.parent() == Some(&destination) {
        return relative(folder, &source);
    }
    let target = destination.join(source.file_name().unwrap_or_default());
    if target.exists() {
        return Err(LibraryError::AlreadyExists);
    }
    fs::rename(&source, &target)?;
    relative(folder, &target)
}

pub fn duplicate(folder: &Folder, path: &str) -> Result<String> {
    let source = folder.existing(path)?;
    if !source.is_file() {
        return Err(LibraryError::NotFound);
    }
    let name = source.file_name().and_then(|name| name.to_str()).ok_or(LibraryError::NotFound)?;
    let target = free_path(source.parent().unwrap_or(folder.root()), name);
    fs::copy(&source, &target)?;
    relative(folder, &target)
}

/// The entry itself, not what a symlink points to, and never the workspace's own folder.
pub(crate) fn movable(folder: &Folder, path: &str) -> Result<PathBuf> {
    folder.existing(path)?;
    let (parent, name) = path.rsplit_once('/').unwrap_or(("", path));
    if name.is_empty() || name == "." {
        return Err(LibraryError::OutsideWorkspace);
    }
    Ok(folder.existing(parent)?.join(name))
}

fn relative(folder: &Folder, path: &Path) -> Result<String> {
    folder.relative(path).ok_or(LibraryError::OutsideWorkspace)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn setup() -> (tempfile::TempDir, Folder) {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        create_folder(&folder, "", "Week 1").unwrap();
        create_file(&folder, "Week 1", "notes", "md", b"# Hi").unwrap();
        (temp, folder)
    }

    #[test]
    fn creating_never_overwrites() {
        let (_temp, folder) = setup();
        assert_eq!(create_file(&folder, "Week 1", "notes.md", "md", b"").unwrap(), "Week 1/notes 2.md");
        assert_eq!(create_folder(&folder, "", "Week 1").unwrap(), "Week 1 2");
    }

    #[test]
    fn renaming_keeps_the_extension_and_refuses_taken_names() {
        let (_temp, folder) = setup();
        assert_eq!(rename(&folder, "Week 1/notes.md", "Summary").unwrap(), "Week 1/Summary.md");
        create_file(&folder, "Week 1", "other", "md", b"").unwrap();
        assert!(matches!(rename(&folder, "Week 1/other.md", "Summary.md"), Err(LibraryError::AlreadyExists)));
    }

    #[test]
    fn moving_checks_the_destination() {
        let (_temp, folder) = setup();
        assert_eq!(move_to(&folder, "Week 1/notes.md", "").unwrap(), "notes.md");
        create_folder(&folder, "Week 1", "Inner").unwrap();
        assert!(matches!(move_to(&folder, "Week 1", "Week 1/Inner"), Err(LibraryError::IntoItself)));
        assert!(move_to(&folder, "", "Week 1").is_err());
        assert!(move_to(&folder, "notes.md", "../").is_err());
    }

    #[test]
    fn duplicates_sit_beside_the_original() {
        let (_temp, folder) = setup();
        assert_eq!(duplicate(&folder, "Week 1/notes.md").unwrap(), "Week 1/notes 2.md");
    }
}
