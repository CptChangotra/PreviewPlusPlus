//! An opened PDF.

use crate::{
    PageImage, PdfError, RenderOptions, Result, annotations,
    navigation::{links, outline},
    render,
    space::PageSpace,
    text,
};
use hayro::hayro_syntax::{LoadPdfError, Pdf, page::Page};
use model::pdf::{Annotation, OutlineItem, PageLink, PageMatch, PageSize, TextLine};
use std::sync::Arc;

/// Cheap to share between threads: the bytes are never modified.
pub struct PdfFile {
    bytes: Arc<Vec<u8>>,
    parsed: Pdf,
}

impl PdfFile {
    pub fn open(bytes: Arc<Vec<u8>>) -> Result<Self> {
        let parsed = Pdf::new(bytes.clone()).map_err(|error| match error {
            LoadPdfError::Decryption(_) => PdfError::Locked,
            LoadPdfError::Invalid => PdfError::Unreadable,
        })?;
        if parsed.pages().is_empty() {
            return Err(PdfError::Unreadable);
        }
        Ok(Self { bytes, parsed })
    }

    pub fn bytes(&self) -> &Arc<Vec<u8>> {
        &self.bytes
    }

    pub fn page_count(&self) -> usize {
        self.parsed.pages().len()
    }

    pub fn page_sizes(&self) -> Vec<PageSize> {
        self.parsed.pages().iter().map(|page| PageSpace::of(page).size()).collect()
    }

    pub fn render(&self, page: usize, options: RenderOptions) -> Result<PageImage> {
        Ok(render::page(self.page(page)?, options))
    }

    pub fn text(&self, page: usize) -> Result<Vec<TextLine>> {
        Ok(text::lines(self.page(page)?))
    }

    /// Every occurrence of `query`, ignoring case, up to `limit`.
    pub fn search(&self, query: &str, limit: usize) -> Vec<PageMatch> {
        let pages = self.parsed.pages().iter().enumerate();
        pages.flat_map(|(index, page)| text::find(&text::lines(page), index, query)).take(limit).collect()
    }

    pub fn annotations(&self) -> Result<Vec<Annotation>> {
        annotations::read_all(&self.document()?, &self.spaces())
    }

    pub fn outline(&self) -> Vec<OutlineItem> {
        self.document().map(|document| outline::read(&document)).unwrap_or_default()
    }

    pub fn links(&self, page: usize) -> Result<Vec<PageLink>> {
        let document = self.document()?;
        let id = document.page_iter().nth(page).ok_or(PdfError::NoSuchPage(page))?;
        Ok(links::read(&document, id, &PageSpace::of(self.page(page)?)))
    }

    /// Whether saving would silently drop the file's encryption.
    pub fn is_encrypted(&self) -> bool {
        self.document().map_or(true, |document| document.was_encrypted() || document.is_encrypted())
    }

    pub(crate) fn page(&self, index: usize) -> Result<&Page<'_>> {
        self.parsed.pages().get(index).ok_or(PdfError::NoSuchPage(index))
    }

    pub(crate) fn spaces(&self) -> Vec<PageSpace> {
        self.parsed.pages().iter().map(PageSpace::of).collect()
    }

    /// The same file in editable form.
    pub(crate) fn document(&self) -> Result<lopdf::Document> {
        Ok(lopdf::Document::load_mem(&self.bytes)?)
    }
}
