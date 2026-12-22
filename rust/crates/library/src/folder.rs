//! The boundary of a workspace.

use crate::{LibraryError, Result};
use std::path::{Component, Path, PathBuf};

/// A folder nothing can climb out of.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Folder {
    /// Absolute, with every symlink resolved.
    root: PathBuf,
}

impl Folder {
    pub fn open(root: impl AsRef<Path>) -> Result<Self> {
        let root = root.as_ref().canonicalize()?;
        if root.is_dir() { Ok(Self { root }) } else { Err(LibraryError::NotFound) }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// Turns a relative path into a real one, whether or not it exists yet.
    pub fn resolve(&self, relative: &str) -> Result<PathBuf> {
        let mut path = self.root.clone();
        for component in Path::new(relative).components() {
            match component {
                Component::Normal(part) => path.push(part),
                Component::CurDir => {}
                // `..`, `/` and `C:` have no honest use in a path the app made itself.
                _ => return Err(LibraryError::OutsideWorkspace),
            }
        }
        let resolved = resolve_symlinks(&path)?;
        if resolved.starts_with(&self.root) { Ok(resolved) } else { Err(LibraryError::OutsideWorkspace) }
    }

    /// Like [`resolve`](Self::resolve), but the file or folder must exist.
    pub fn existing(&self, relative: &str) -> Result<PathBuf> {
        let path = self.resolve(relative)?;
        if path.exists() { Ok(path) } else { Err(LibraryError::NotFound) }
    }

    /// The path the app uses for a real file, or `None` when it lies elsewhere.
    pub fn relative(&self, path: &Path) -> Option<String> {
        let relative = path.strip_prefix(&self.root).ok()?;
        let parts: Option<Vec<&str>> = relative.components().map(|part| part.as_os_str().to_str()).collect();
        Some(parts?.join("/"))
    }
}

/// Follows symlinks as far as the path exists. The rest cannot contain any.
fn resolve_symlinks(path: &Path) -> Result<PathBuf> {
    let mut missing = Vec::new();
    let mut existing = path;
    loop {
        // Unlike `exists`, this also sees a symlink whose target is missing.
        if existing.symlink_metadata().is_ok() {
            let mut resolved = existing.canonicalize()?;
            resolved.extend(missing.iter().rev());
            return Ok(resolved);
        }
        let (Some(parent), Some(name)) = (existing.parent(), existing.file_name()) else {
            return Err(LibraryError::NotFound);
        };
        missing.push(name);
        existing = parent;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn stays_inside() {
        let outer = tempfile::tempdir().unwrap();
        fs::create_dir(outer.path().join("work")).unwrap();
        fs::write(outer.path().join("secret.txt"), "x").unwrap();
        let folder = Folder::open(outer.path().join("work")).unwrap();

        assert!(folder.resolve("notes/new.md").is_ok());
        assert_eq!(folder.resolve("").unwrap(), folder.root());
        for path in ["../secret.txt", "/etc/passwd", "a/../../secret.txt"] {
            assert!(matches!(folder.resolve(path), Err(LibraryError::OutsideWorkspace)), "{path}");
        }
    }

    #[cfg(unix)]
    #[test]
    fn symlinks_cannot_lead_out() {
        let outer = tempfile::tempdir().unwrap();
        fs::create_dir(outer.path().join("work")).unwrap();
        fs::write(outer.path().join("secret.txt"), "x").unwrap();
        let folder = Folder::open(outer.path().join("work")).unwrap();
        std::os::unix::fs::symlink(outer.path(), folder.root().join("up")).unwrap();
        std::os::unix::fs::symlink(outer.path().join("missing"), folder.root().join("dangling")).unwrap();

        assert!(matches!(folder.resolve("up/secret.txt"), Err(LibraryError::OutsideWorkspace)));
        assert!(matches!(folder.resolve("up/new.txt"), Err(LibraryError::OutsideWorkspace)));
        assert!(folder.resolve("dangling").is_err());
    }
}
