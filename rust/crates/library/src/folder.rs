//! The boundary of a workspace.

use crate::{LibraryError, Result};
use std::{
    path::{Component, Path, PathBuf},
    sync::Arc,
};

/// A folder nothing can climb out of.
///
/// Relative paths are always inside of it. Files from elsewhere have absolute paths, and count
/// only if they were let in with [`with_files`](Self::with_files).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Folder {
    /// Absolute, with every symlink resolved. Empty when there are only files from elsewhere.
    root: PathBuf,
    /// Other folders that absolute paths may lead to.
    others: Arc<[PathBuf]>,
}

impl Folder {
    pub fn open(root: impl AsRef<Path>) -> Result<Self> {
        let root = root.as_ref().canonicalize()?;
        if root.is_dir() { Ok(Self { root, others: Arc::default() }) } else { Err(LibraryError::NotFound) }
    }

    /// No folder at all, for documents from different places.
    pub fn nowhere() -> Self {
        Self { root: PathBuf::new(), others: Arc::default() }
    }

    /// Lets files from elsewhere in, by their absolute paths. The folders they are in come with
    /// them, because a note has its pictures there, and a copy of a file is saved next to it.
    pub fn with_files<'a>(self, files: impl IntoIterator<Item = &'a str>) -> Self {
        let mut others: Vec<PathBuf> = files
            .into_iter()
            .filter_map(|file| Path::new(file).canonicalize().ok()?.parent().map(Path::to_owned))
            .chain(self.others.iter().cloned())
            .filter(|folder| self.root.as_os_str().is_empty() || !folder.starts_with(&self.root))
            .collect();
        others.sort();
        others.dedup();
        Self { others: others.into(), ..self }
    }

    /// Lets everything in `folder` in, by absolute paths.
    pub fn with_folder(self, folder: &Self) -> Self {
        let others = self.others.iter().cloned().chain([folder.root.clone()]).collect();
        Self { others, ..self }
    }

    /// Empty when there is none.
    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn has_root(&self) -> bool {
        !self.root.as_os_str().is_empty()
    }

    /// Turns the path of a document into a real one, whether or not it exists yet.
    pub fn resolve(&self, path: &str) -> Result<PathBuf> {
        if Path::new(path).is_absolute() {
            let resolved = resolve_symlinks(Path::new(path))?;
            return if self.contains(&resolved) { Ok(resolved) } else { Err(LibraryError::OutsideWorkspace) };
        }
        if !self.has_root() {
            return Err(LibraryError::OutsideWorkspace);
        }
        self.resolve_inside(path)
    }

    fn contains(&self, path: &Path) -> bool {
        (self.has_root() && path.starts_with(&self.root)) || self.others.iter().any(|other| path.starts_with(other))
    }

    fn resolve_inside(&self, relative: &str) -> Result<PathBuf> {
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
        let Some(relative) = path.strip_prefix(&self.root).ok().filter(|_| self.has_root()) else {
            return self.contains(path).then(|| path.to_str().map(str::to_owned))?;
        };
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

    #[test]
    fn files_from_elsewhere_have_absolute_paths() {
        let temp = tempfile::tempdir().unwrap();
        let base = temp.path().canonicalize().unwrap();
        for folder in ["course", "papers", "private"] {
            std::fs::create_dir(base.join(folder)).unwrap();
            std::fs::write(base.join(folder).join("a.md"), "").unwrap();
        }
        let path = |name: &str| base.join(name).to_str().unwrap().to_owned();
        let course = Folder::open(base.join("course")).unwrap().with_files([path("papers/a.md").as_str()]);
        assert_eq!(course.existing(&path("papers/a.md")).unwrap(), base.join("papers/a.md"));
        assert_eq!(course.relative(&base.join("papers/a.md")), Some(path("papers/a.md")));
        assert_eq!(course.relative(&base.join("course/a.md")).as_deref(), Some("a.md"));
        assert!(course.resolve(&path("private/a.md")).is_err());
        assert!(course.resolve(&path("papers/../private/a.md")).is_err());

        let alone = Folder::nowhere().with_files([path("papers/a.md").as_str()]);
        assert!(alone.existing(&path("papers/a.md")).is_ok());
        assert!(alone.resolve("a.md").is_err() && alone.resolve("").is_err(), "there is no folder to be relative to");
        assert!(alone.existing(&path("course/a.md")).is_err());
        assert!(alone.with_folder(&course).existing(&path("course/a.md")).is_ok());
    }
}
