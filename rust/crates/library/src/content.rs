//! Reading and saving files.

use crate::{Folder, LibraryError, Result, names::free_path, version_of};
use model::{
    document::{DocumentKind, FileVersion},
    file::TextFile,
};
use std::{
    fs::{self, File},
    io::Write,
    path::Path,
};

pub fn read_bytes(folder: &Folder, path: &str) -> Result<Vec<u8>> {
    Ok(fs::read(folder.existing(path)?)?)
}

/// The content of a file that is text. Of rich text this is the source, see [`read_words`].
pub fn read_text(folder: &Folder, path: &str) -> Result<TextFile> {
    let bytes = read_bytes(folder, path)?;
    let version = version_of(&bytes);
    let text = if DocumentKind::detect(path) == Some(DocumentKind::Rtf) {
        rtf::to_source(&bytes)
    } else {
        String::from_utf8(bytes).map_err(|_| LibraryError::NotText)?
    };
    Ok(TextFile { text, version })
}

/// The text of a file as people read it.
pub fn read_words(folder: &Folder, path: &str) -> Result<String> {
    let text = read_text(folder, path)?.text;
    if DocumentKind::detect(path) != Some(DocumentKind::Rtf) {
        return Ok(text);
    }
    rtf::read(&text).map(|document| document.text).map_err(|_| LibraryError::NotRichText)
}

/// Saves new content, unless the file is no longer the version the edit was based on.
pub fn replace(folder: &Folder, path: &str, base: &FileVersion, bytes: &[u8]) -> Result<FileVersion> {
    let target = folder.existing(path)?;
    if version_of(&fs::read(&target)?) != *base {
        return Err(LibraryError::Conflict);
    }
    write_whole(&target, bytes)?;
    Ok(version_of(bytes))
}

/// Saves the file whatever is on the disk now, even when it is gone.
pub fn overwrite(folder: &Folder, path: &str, bytes: &[u8]) -> Result<FileVersion> {
    let target = folder.resolve(path)?;
    if target.is_dir() {
        return Err(LibraryError::AlreadyExists);
    }
    write_whole(&target, bytes)?;
    Ok(version_of(bytes))
}

/// Saves a new file, numbering its name if that is taken. Returns the relative path.
pub fn write_new(folder: &Folder, parent: &str, name: &str, bytes: &[u8]) -> Result<String> {
    let parent = folder.existing(parent)?;
    let target = free_path(&parent, crate::check_name(name)?);
    write_whole(&target, bytes)?;
    folder.relative(&target).ok_or(LibraryError::OutsideWorkspace)
}

/// Readers see the old file or the new one, never half of either, even after a power cut.
fn write_whole(target: &Path, bytes: &[u8]) -> Result<()> {
    let name = target.file_name().unwrap_or_default().to_string_lossy();
    let temporary = target.with_file_name(format!(".{name}.{}.tmp", uuid::Uuid::new_v4().simple()));
    let written = (|| {
        let mut file = File::create_new(&temporary)?;
        file.write_all(bytes)?;
        if let Ok(existing) = target.metadata() {
            file.set_permissions(existing.permissions())?;
        }
        file.sync_all()?;
        fs::rename(&temporary, target)
    })();
    if written.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    Ok(written?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn saving_over_someone_elses_change_is_refused() {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        let path = write_new(&folder, "", "note.md", b"one").unwrap();
        let first = read_text(&folder, &path).unwrap().version;
        let second = replace(&folder, &path, &first, b"two").unwrap();

        assert!(matches!(replace(&folder, &path, &first, b"three"), Err(LibraryError::Conflict)));
        assert_eq!(read_text(&folder, &path).unwrap(), TextFile { text: "two".into(), version: second });
        assert_eq!(fs::read_dir(temp.path()).unwrap().count(), 1, "no temporary files stay behind");
    }

    #[test]
    fn rich_text_has_a_source_and_words() {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        let path = write_new(&folder, "", "old.rtf", b"{\\rtf1\\ansi gr\xfc\xdfe}").unwrap();
        assert_eq!(read_text(&folder, &path).unwrap().text, r"{\rtf1\ansi gr\'fc\'dfe}");
        assert_eq!(read_words(&folder, &path).unwrap(), "grüße");
        let wrong = write_new(&folder, "", "wrong.rtf", b"not rich text").unwrap();
        assert!(matches!(read_words(&folder, &wrong), Err(LibraryError::NotRichText)));
    }

    #[test]
    fn overwriting_brings_a_lost_file_back() {
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        assert!(matches!(replace(&folder, "note.md", &version_of(b""), b"one"), Err(LibraryError::NotFound)));

        let version = overwrite(&folder, "note.md", b"one").unwrap();
        assert_eq!(read_text(&folder, "note.md").unwrap(), TextFile { text: "one".into(), version });
        assert!(overwrite(&folder, "../note.md", b"one").is_err());
    }

    #[cfg(unix)]
    #[test]
    fn saving_keeps_permissions() {
        use std::os::unix::fs::PermissionsExt;
        let temp = tempfile::tempdir().unwrap();
        let folder = Folder::open(temp.path()).unwrap();
        let path = write_new(&folder, "", "note.md", b"one").unwrap();
        let real = temp.path().join(&path);
        fs::set_permissions(&real, fs::Permissions::from_mode(0o640)).unwrap();
        replace(&folder, &path, &version_of(b"one"), b"two").unwrap();
        assert_eq!(fs::metadata(&real).unwrap().permissions().mode() & 0o777, 0o640);
    }
}
