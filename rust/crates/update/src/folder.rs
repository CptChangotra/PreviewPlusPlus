//! Where a package waits until it is installed.

use std::{fs, io, path::Path};
use tempfile::TempDir;

const PREFIX: &str = "update-";

/// A new folder in `cache` that nobody but the current user can open, and that disappears when it
/// is dropped. The package in it is installed by root, so no one else may get a chance to swap it,
/// as they could in `/tmp`.
pub fn create(cache: &Path) -> io::Result<TempDir> {
    fs::create_dir_all(cache)?;
    remove_leftovers(cache);
    let mut builder = tempfile::Builder::new();
    builder.prefix(PREFIX);
    #[cfg(unix)]
    {
        let only_the_user = std::os::unix::fs::PermissionsExt::from_mode(0o700);
        builder.permissions(only_the_user);
    }
    builder.tempdir_in(cache)
}

/// If the app is closed during a download, nothing is left to clean up after it. The next one does.
fn remove_leftovers(cache: &Path) {
    let entries = fs::read_dir(cache).into_iter().flatten().flatten();
    for entry in entries.filter(|entry| entry.file_name().to_string_lossy().starts_with(PREFIX)) {
        // A download that is just being stopped may be faster, and that is fine.
        let _ = fs::remove_dir_all(entry.path());
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::os::unix::fs::{PermissionsExt, symlink};

    #[test]
    fn only_the_user_can_open_it() {
        let temp = tempfile::tempdir().unwrap();
        let folder = create(&temp.path().join("cache/app")).unwrap();
        assert_eq!(fs::metadata(folder.path()).unwrap().permissions().mode() & 0o777, 0o700);
    }

    #[test]
    fn leftovers_go_and_everything_else_stays() {
        let temp = tempfile::tempdir().unwrap();
        let cache = temp.path().join("cache");
        fs::create_dir_all(cache.join("update-old/deep")).unwrap();
        fs::create_dir_all(cache.join("other")).unwrap();
        let elsewhere = temp.path().join("elsewhere");
        fs::create_dir(&elsewhere).unwrap();
        fs::write(elsewhere.join("precious"), "").unwrap();
        symlink(&elsewhere, cache.join("update-link")).unwrap();
        let _folder = create(&cache).unwrap();
        assert!(!cache.join("update-old").exists());
        assert!(cache.join("other").exists());
        assert!(elsewhere.join("precious").exists(), "links are not followed");
    }
}
