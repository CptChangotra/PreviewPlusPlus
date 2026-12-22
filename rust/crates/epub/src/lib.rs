//! EPUB books: a ZIP archive of web pages with a table of contents.

mod archive;
mod contents;
mod package;
mod text;
mod xml;

use archive::Archive;
use model::{epub::Book, search::Place};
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
}

impl EpubFile {
    pub fn open(path: &Path) -> Result<Self> {
        let mut archive = Archive::open(path)?;
        let book = package::read(&mut archive)?;
        Ok(Self { archive, book })
    }

    /// Any file inside the book, such as a chapter or a picture.
    pub fn file(&mut self, href: &str) -> Result<Vec<u8>> {
        self.archive.read(href)
    }

    /// The words of one chapter.
    pub fn chapter_text(&mut self, chapter: usize) -> Result<String> {
        let href = self.book.chapters.get(chapter).ok_or(EpubError::Unreadable)?.href.clone();
        Ok(text::extract(&self.file(&href)?))
    }

    /// Paragraphs that contain `query`, ignoring case.
    pub fn search(&mut self, query: &str) -> Vec<(Place, String)> {
        let query = query.to_lowercase();
        let mut found = Vec::new();
        for chapter in 0..self.book.chapters.len() {
            let text = self.chapter_text(chapter).unwrap_or_default();
            let matching = text.lines().filter(|line| line.to_lowercase().contains(&query));
            found.extend(matching.map(|line| (Place::Chapter(chapter), line.to_owned())));
        }
        found
    }
}
