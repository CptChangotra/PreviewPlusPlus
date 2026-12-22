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

impl TrashCan {
    pub fn discard(&self, folder: &Folder, path: &str) -> Result<()> {
        let source = movable(folder, path)?;
        match self {
            Self::System => Ok(trash::delete(source)?),
            Self::Folder(trash) => {
                fs::create_dir_all(trash)?;
                let name = source.file_name().and_then(|name| name.to_str()).ok_or(LibraryError::NotFound)?;
                let seconds = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs();
                Ok(fs::rename(&source, free_path(trash, &format!("{seconds} {name}")))?)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deleted_files_can_be_found_again() {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        let trash = TrashCan::Folder(temp.path().join(".trash"));
        fs::write(temp.path().join("a.md"), "precious").unwrap();
        trash.discard(&folder, "a.md").unwrap();
        assert!(!temp.path().join("a.md").exists());
        let kept = fs::read_dir(temp.path().join(".trash")).unwrap().next().unwrap().unwrap();
        assert_eq!(fs::read_to_string(kept.path()).unwrap(), "precious");
        assert!(trash.discard(&folder, "").is_err(), "the workspace itself cannot be deleted");
    }
}
