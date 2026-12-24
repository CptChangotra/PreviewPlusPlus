//! Deleting without regret.

use crate::{Folder, LibraryError, Result, names::free_path, operations::movable};
use std::{
    fs,
    path::PathBuf,
    time::{SystemTime, UNIX_EPOCH},
};

/// Where deleted files go. Nothing is ever erased.
#[derive(Clone, Debug)]
pub enum TrashCan {
    /// The desktop's own trash.
    System,
    /// A folder on the same disk as the documents, for containers, which have no desktop.
    Folder(PathBuf),
}

/// What it takes to get a file or folder back.
#[derive(Clone, Debug)]
pub struct Discarded {
    /// Where it was.
    pub original: PathBuf,
    /// Where it is now. The desktop's trash has to be asked for that.
    kept: Option<PathBuf>,
}

impl TrashCan {
    pub fn discard(&self, folder: &Folder, path: &str) -> Result<Discarded> {
        let original = movable(folder, path)?;
        let kept = match self {
            Self::System => {
                trash::delete(&original)?;
                None
            }
            Self::Folder(trash) => {
                fs::create_dir_all(trash)?;
                let name = original.file_name().and_then(|name| name.to_str()).ok_or(LibraryError::NotFound)?;
                let seconds = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs();
                let kept = free_path(trash, &format!("{seconds} {name}"));
                fs::rename(&original, &kept)?;
                Some(kept)
            }
        };
        Ok(Discarded { original, kept })
    }
}

impl Discarded {
    /// Puts it back where it was. Never replaces what took its place in the meantime.
    pub fn restore(&self) -> Result<()> {
        if self.original.symlink_metadata().is_ok() {
            return Err(LibraryError::AlreadyExists);
        }
        if let Some(parent) = self.original.parent() {
            fs::create_dir_all(parent)?;
        }
        match &self.kept {
            Some(kept) => Ok(fs::rename(kept, &self.original)?),
            None => {
                let items = trash::os_limited::list()?.into_iter().filter(|item| item.original_path() == self.original);
                let newest = items.max_by_key(|item| item.time_deleted).ok_or(LibraryError::NotFound)?;
                Ok(trash::os_limited::restore_all([newest])?)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deleted_files_come_back() {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        let trash = TrashCan::Folder(temp.path().join(".trash"));
        let file = temp.path().join("week/a.md");
        fs::create_dir(temp.path().join("week")).unwrap();
        fs::write(&file, "precious").unwrap();
        let discarded = trash.discard(&folder, "week/a.md").unwrap();
        assert!(!file.exists());
        assert_eq!(fs::read_dir(temp.path().join(".trash")).unwrap().count(), 1);

        fs::write(&file, "new").unwrap();
        assert!(matches!(discarded.restore(), Err(LibraryError::AlreadyExists)));
        fs::remove_dir_all(temp.path().join("week")).unwrap();
        discarded.restore().unwrap();
        assert_eq!(fs::read_to_string(&file).unwrap(), "precious");
        assert!(trash.discard(&folder, "").is_err(), "the workspace itself cannot be deleted");
    }
}
