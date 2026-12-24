//! Fetching a package, and making sure that it is the right one.

use crate::{File, Result, Source, UpdateError, folder};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{self, BufRead, Read, Write},
    ops::ControlFlow,
    path::{Path, PathBuf},
};
use tempfile::TempDir;

/// The place for a package that is about to be downloaded.
#[derive(Debug)]
pub struct Download {
    file: File,
    /// Every download has its own, so that one that is still stopping cannot disturb the next.
    folder: TempDir,
}

/// A package that has arrived whole. Dropping it deletes it.
#[derive(Debug)]
pub struct Package(Download);

impl Download {
    /// Makes room in the folder `cache`, and removes what earlier downloads have left there.
    pub fn prepare(file: &File, cache: &Path) -> Result<Self> {
        if file.sha256.is_none() {
            return Err(UpdateError::NoChecksum);
        }
        Ok(Self { file: file.clone(), folder: folder::create(cache)? })
    }

    /// Fetches the file. `advance` hears how many bytes have arrived, and decides whether to go on.
    pub fn run(self, source: &dyn Source, mut advance: impl FnMut(u64) -> ControlFlow<()>) -> Result<Package> {
        let file = &self.file;
        let part = self.folder.path().join(format!("{}.part", file.name));
        let mut incoming = source.open(&file.url)?;
        let mut stored = fs::File::create(&part)?;
        let mut buffer = vec![0; 64 * 1024];
        let mut done = 0;
        loop {
            if advance(done).is_break() {
                return Err(UpdateError::Stopped);
            }
            let count = match incoming.read(&mut buffer) {
                Ok(0) => break,
                Ok(count) => count,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => return Err(UpdateError::BrokeOff),
            };
            done += count as u64;
            if done > file.size {
                return Err(UpdateError::WrongFile);
            }
            stored.write_all(&buffer[..count])?;
        }
        stored.sync_all()?;
        if done < file.size {
            return Err(UpdateError::BrokeOff);
        }
        let package = Package(self);
        fs::rename(part, package.path())?;
        package.check()?;
        Ok(package)
    }
}

impl Package {
    pub fn path(&self) -> PathBuf {
        self.0.folder.path().join(&self.0.file.name)
    }

    /// Whether this is, bit by bit, the file that GitHub has. Asked again before installing,
    /// because hours may have passed since the download.
    pub fn check(&self) -> Result<()> {
        let mut hash = Sha256::new();
        let mut stored = io::BufReader::with_capacity(64 * 1024, fs::File::open(self.path())?);
        loop {
            let piece = stored.fill_buf()?;
            if piece.is_empty() {
                break;
            }
            hash.update(piece);
            let count = piece.len();
            stored.consume(count);
        }
        let found: String = hash.finalize().iter().map(|byte| format!("{byte:02x}")).collect();
        if self.0.file.sha256.as_ref() == Some(&found) { Ok(()) } else { Err(UpdateError::WrongFile) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CONTENT: &[u8] = b"abc";
    const SHA256: &str = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";

    /// Sends the same bytes for every address.
    struct Sends(&'static [u8]);

    impl Source for Sends {
        fn releases(&self) -> Result<String> {
            Err(UpdateError::Unreachable)
        }
        fn open(&self, _: &str) -> Result<Box<dyn Read>> {
            Ok(Box::new(self.0))
        }
    }

    fn file(size: u64, sha256: Option<&str>) -> File {
        File { name: "app.rpm".into(), url: String::new(), size, sha256: sha256.map(Into::into) }
    }

    /// Downloads into a new folder. Also says what is left in it afterwards.
    fn download(sent: &'static [u8], file: &File, advance: ControlFlow<()>) -> (Result<Package>, usize, TempDir) {
        let temp = tempfile::tempdir().unwrap();
        let folder = temp.path().join("update");
        let result = Download::prepare(file, &folder).and_then(|new| new.run(&Sends(sent), |_| advance));
        let left = fs::read_dir(folder).map_or(0, Iterator::count);
        (result, left, temp)
    }

    #[test]
    fn the_right_file_arrives() {
        let mut heard = Vec::new();
        let temp = tempfile::tempdir().unwrap();
        let advance = |done| {
            heard.push(done);
            ControlFlow::Continue(())
        };
        let download = Download::prepare(&file(3, Some(SHA256)), &temp.path().join("update")).unwrap();
        let package = download.run(&Sends(CONTENT), advance).unwrap();
        assert_eq!(fs::read(package.path()).unwrap(), CONTENT);
        assert_eq!(package.path().file_name().unwrap(), "app.rpm");
        assert_eq!(fs::read_dir(package.0.folder.path()).unwrap().count(), 1, "no .part is left");
        assert_eq!(heard, [0, 3]);

        fs::write(package.path(), "abd").unwrap();
        assert!(matches!(package.check(), Err(UpdateError::WrongFile)), "changed after the download");
        let path = package.path();
        drop(package);
        assert!(!path.exists());
    }

    #[test]
    fn a_wrong_file_is_refused_and_nothing_stays() {
        let wrong = "0".repeat(64);
        let cases = [
            ("other content", CONTENT, file(3, Some(&wrong)), "WrongFile"),
            ("too long", b"abcd", file(3, Some(SHA256)), "WrongFile"),
            ("too short", b"ab", file(3, Some(SHA256)), "BrokeOff"),
            ("no checksum", CONTENT, file(3, None), "NoChecksum"),
        ];
        for (name, sent, file, expected) in cases {
            let (result, left, _temp) = download(sent, &file, ControlFlow::Continue(()));
            assert_eq!(format!("{:?}", result.unwrap_err()), expected, "{name}");
            assert_eq!(left, 0, "{name}");
        }
    }

    #[test]
    fn stopping_leaves_nothing_behind() {
        let (result, left, _temp) = download(CONTENT, &file(3, Some(SHA256)), ControlFlow::Break(()));
        assert!(matches!(result, Err(UpdateError::Stopped)));
        assert_eq!(left, 0);
    }
}
