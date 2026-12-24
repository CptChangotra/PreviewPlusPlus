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

/// A package that is about to be downloaded, or the part of it that has arrived. Dropping it deletes it.
#[derive(Debug)]
pub struct Download {
    file: File,
    /// How many bytes have arrived.
    done: u64,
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
        Ok(Self { file: file.clone(), done: 0, folder: folder::create(cache)? })
    }

    pub fn done(&self) -> u64 {
        self.done
    }

    /// Fetches the file, or what is missing of it after an earlier try. `advance` hears how many bytes
    /// have arrived, and decides whether to go on.
    pub fn run(&mut self, source: &dyn Source, mut advance: impl FnMut(u64) -> ControlFlow<()>) -> Result<()> {
        if self.done == self.file.size {
            return Ok(());
        }
        let mut incoming = source.open(&self.file.url, self.done)?;
        let mut stored = fs::File::options().create(true).append(true).open(self.part())?;
        if incoming.from != self.done {
            stored.set_len(0)?;
            self.done = 0;
        }
        let mut buffer = vec![0; 64 * 1024];
        loop {
            if advance(self.done).is_break() {
                return Err(UpdateError::Stopped);
            }
            let count = match incoming.body.read(&mut buffer) {
                Ok(0) => break,
                Ok(count) => count,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => return Err(UpdateError::BrokeOff),
            };
            if self.done + count as u64 > self.file.size {
                return Err(UpdateError::WrongFile);
            }
            stored.write_all(&buffer[..count])?;
            self.done += count as u64;
        }
        stored.sync_all()?;
        if self.done < self.file.size { Err(UpdateError::BrokeOff) } else { Ok(()) }
    }

    /// Makes sure that everything has arrived as it should.
    pub fn finish(self) -> Result<Package> {
        let part = self.part();
        let package = Package(self);
        fs::rename(part, package.path())?;
        package.check()?;
        Ok(package)
    }

    fn part(&self) -> PathBuf {
        self.folder.path().join(format!("{}.part", self.file.name))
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
    use crate::Incoming;

    const CONTENT: &[u8] = b"abc";
    const SHA256: &str = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";

    /// Sends the same bytes for every address, from the place it is asked for if `knows_parts`.
    struct Sends {
        bytes: &'static [u8],
        knows_parts: bool,
    }

    impl Source for Sends {
        fn releases(&self) -> Result<String> {
            Err(UpdateError::Unreachable)
        }
        fn open(&self, _: &str, from: u64) -> Result<Incoming> {
            let from = if self.knows_parts { from } else { 0 };
            // One byte at a time, so that there is something between the start and the end.
            Ok(Incoming { from, body: Box::new(OneByOne(&self.bytes[from as usize..])) })
        }
    }

    struct OneByOne(&'static [u8]);

    impl Read for OneByOne {
        fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
            self.0.read(&mut buffer[..1])
        }
    }

    fn sends(bytes: &'static [u8]) -> Sends {
        Sends { bytes, knows_parts: true }
    }

    fn file(size: u64, sha256: Option<&str>) -> File {
        File { name: "app.rpm".into(), url: String::new(), size, sha256: sha256.map(Into::into) }
    }

    /// Downloads into a new folder. Also says what is left in it afterwards.
    fn download(sent: &'static [u8], file: &File, advance: ControlFlow<()>) -> (Result<Package>, usize, TempDir) {
        let temp = tempfile::tempdir().unwrap();
        let folder = temp.path().join("update");
        let result = Download::prepare(file, &folder).and_then(|mut new| {
            new.run(&sends(sent), |_| advance)?;
            new.finish()
        });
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
        let mut download = Download::prepare(&file(3, Some(SHA256)), &temp.path().join("update")).unwrap();
        download.run(&sends(CONTENT), advance).unwrap();
        let package = download.finish().unwrap();
        assert_eq!(fs::read(package.path()).unwrap(), CONTENT);
        assert_eq!(package.path().file_name().unwrap(), "app.rpm");
        assert_eq!(fs::read_dir(package.0.folder.path()).unwrap().count(), 1, "no .part is left");
        assert_eq!(heard, [0, 1, 2, 3]);

        fs::write(package.path(), "abd").unwrap();
        assert!(matches!(package.check(), Err(UpdateError::WrongFile)), "changed after the download");
        let path = package.path();
        drop(package);
        assert!(!path.exists());
    }

    /// Interrupts a download after two bytes. Says where it goes on, and what arrives in the end.
    fn interrupt(knows_parts: bool) -> (Vec<u64>, Vec<u8>) {
        let temp = tempfile::tempdir().unwrap();
        let source = Sends { bytes: CONTENT, knows_parts };
        let mut download = Download::prepare(&file(3, Some(SHA256)), &temp.path().join("update")).unwrap();
        let until_two = |done| if done < 2 { ControlFlow::Continue(()) } else { ControlFlow::Break(()) };
        assert!(matches!(download.run(&source, until_two), Err(UpdateError::Stopped)));
        assert_eq!(download.done(), 2);
        let mut heard = Vec::new();
        let advance = |done| {
            heard.push(done);
            ControlFlow::Continue(())
        };
        download.run(&source, advance).unwrap();
        let package = download.finish().unwrap();
        (heard, fs::read(package.path()).unwrap())
    }

    #[test]
    fn it_goes_on_where_it_stopped() {
        assert_eq!(interrupt(true), (vec![2, 3], CONTENT.to_vec()));
        assert_eq!(interrupt(false), (vec![0, 1, 2, 3], CONTENT.to_vec()), "whoever sends everything is heard out");
    }

    #[test]
    fn a_whole_file_is_not_asked_for_again() {
        let temp = tempfile::tempdir().unwrap();
        let mut download = Download::prepare(&file(3, Some(SHA256)), &temp.path().join("update")).unwrap();
        let until_the_end = |done| if done < 3 { ControlFlow::Continue(()) } else { ControlFlow::Break(()) };
        assert!(download.run(&sends(CONTENT), until_the_end).is_err());
        download.run(&sends(b""), |_| ControlFlow::Break(())).unwrap();
        assert!(download.finish().is_ok());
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
