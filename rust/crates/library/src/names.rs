//! Names for files and folders.

use crate::{LibraryError, Result};
use std::path::{Path, PathBuf};

/// Returns the trimmed name if it works on Linux and Windows alike, so folders can be shared.
pub fn check_name(name: &str) -> Result<&str> {
    let name = name.trim();
    let is_forbidden = |c: char| c.is_control() || r#"/\:*?"<>|"#.contains(c);
    if name.is_empty()
        || name.starts_with('.')
        || name.ends_with('.')
        || name.contains(is_forbidden)
        || name.len() > 240
    {
        return Err(LibraryError::BadName(name.to_owned()));
    }
    Ok(name)
}

/// `name` in `folder`, or "name 2", "name 3" and so on when it is taken.
pub fn free_path(folder: &Path, name: &str) -> PathBuf {
    let (stem, extension) = match name.rsplit_once('.') {
        Some((stem, extension)) if !stem.is_empty() => (stem, format!(".{extension}")),
        _ => (name, String::new()),
    };
    let numbered = (2..).map(|number| folder.join(format!("{stem} {number}{extension}")));
    std::iter::once(folder.join(name))
        .chain(numbered)
        .find(|path| path.symlink_metadata().is_err())
        .expect("the numbers do not run out")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_ordinary_names_only() {
        assert_eq!(check_name("  Übung 1.pdf ").unwrap(), "Übung 1.pdf");
        for bad in ["", "  ", ".hidden", "..", "a/b", r"a\b", "what?", "dot."] {
            assert!(check_name(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn numbers_taken_names() {
        let folder = tempfile::tempdir().unwrap();
        std::fs::write(folder.path().join("a.md"), "").unwrap();
        std::fs::write(folder.path().join("a 2.md"), "").unwrap();
        assert_eq!(free_path(folder.path(), "a.md"), folder.path().join("a 3.md"));
        assert_eq!(free_path(folder.path(), "b.md"), folder.path().join("b.md"));
    }
}
