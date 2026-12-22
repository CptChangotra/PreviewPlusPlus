use crate::{EpubError, Result};
use std::{
    fs::File,
    io::{BufReader, Read},
    path::Path,
};
use zip::{ZipArchive, result::ZipError};

/// Far more than any real chapter or picture. Stops archives built to fill the memory.
const MAX_FILE_BYTES: u64 = 128 * 1024 * 1024;

pub struct Archive(ZipArchive<BufReader<File>>);

impl Archive {
    pub fn open(path: &Path) -> Result<Self> {
        let file = BufReader::new(File::open(path)?);
        ZipArchive::new(file).map(Self).map_err(|_| EpubError::Unreadable)
    }

    pub fn read(&mut self, name: &str) -> Result<Vec<u8>> {
        let file = self.0.by_name(name).map_err(|error| match error {
            ZipError::Io(error) => EpubError::Io(error),
            _ => EpubError::NoSuchFile(name.to_owned()),
        })?;
        let mut bytes = Vec::new();
        file.take(MAX_FILE_BYTES).read_to_end(&mut bytes)?;
        Ok(bytes)
    }
}

/// Resolves a percent-encoded link found in the file `base`, dropping any `#anchor`.
pub fn resolve(base: &str, href: &str) -> Option<String> {
    let href = href.split('#').next().unwrap_or_default();
    let href = percent_encoding::percent_decode_str(href).decode_utf8().ok()?;
    let mut parts: Vec<&str> = base.split('/').collect();
    parts.pop();
    for part in href.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop()?;
            }
            part => parts.push(part),
        }
    }
    Some(parts.join("/"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn links_are_relative_to_their_file_and_stay_in_the_book() {
        assert_eq!(resolve("OEBPS/text/ch1.xhtml", "../img/a%20b.png#x").as_deref(), Some("OEBPS/img/a b.png"));
        assert_eq!(resolve("content.opf", "ch1.xhtml").as_deref(), Some("ch1.xhtml"));
        assert_eq!(resolve("content.opf", "../../etc/passwd"), None);
    }
}
