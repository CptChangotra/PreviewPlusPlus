//! EPUB books: a ZIP archive of web pages with a table of contents.

mod archive;
mod contents;
mod finding;
mod package;
mod text;
mod whole;
mod xml;

use archive::Archive;
use model::book::Book;
use std::path::Path;

pub type Result<T> = std::result::Result<T, EpubError>;

#[derive(Debug, thiserror::Error)]
pub enum EpubError {
    #[error("This file is not a readable EPUB book.")]
    Unreadable,
    #[error("The book has no file “{0}”.")]
    NoSuchFile(String),
    #[error("The book could not be read: {0}")]
    Io(#[from] std::io::Error),
}

pub struct EpubFile {
    archive: Archive,
    pub book: Book,
    /// The name of the cover picture inside the book.
    pub cover: Option<String>,
}

impl EpubFile {
    pub fn open(path: &Path) -> Result<Self> {
        let mut archive = Archive::open(path)?;
        let (book, cover) = package::read(&mut archive)?;
        Ok(Self { archive, book, cover })
    }

    /// Any file inside the book, such as a chapter or a picture.
    pub fn file(&mut self, href: &str) -> Result<Vec<u8>> {
        self.archive.read(href)
    }

    /// A chapter with everything it needs in one file. `style` is added to its own.
    pub fn whole_chapter(&mut self, href: &str, style: &str) -> Result<Vec<u8>> {
        whole::chapter(&mut self.archive, href, style)
    }

    /// The words of one chapter.
    pub fn chapter_text(&mut self, chapter: usize) -> Result<String> {
        let href = self.book.chapters.get(chapter).ok_or(EpubError::Unreadable)?.href.clone();
        Ok(text::extract(&self.file(&href)?))
    }
}
