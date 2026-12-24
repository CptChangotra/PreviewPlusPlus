//! An opened PDF.

use crate::{
    PageImage, PdfError, RenderOptions, Result, annotations,
    navigation::{labels, links, outline},
    render,
    space::PageSpace,
    text,
};
use hayro::hayro_syntax::{LoadPdfError, Pdf, page::Page};
use model::pdf::{Annotation, OutlineItem, PageLink, PageSize, TextLine};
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

    pub fn annotations(&self) -> Result<Vec<Annotation>> {
        annotations::read_all(&self.document()?, &self.spaces())
    }

    /// The whole picture of a picture annotation.
    pub fn annotation_picture(&self, id: &str) -> Result<PageImage> {
        annotations::whole_picture(self.document()?, id)
    }

    pub fn outline(&self) -> Vec<OutlineItem> {
        self.document().map(|document| outline::read(&document)).unwrap_or_default()
    }

    /// One name per page, or nothing when the pages are simply counted.
    pub fn labels(&self) -> Vec<String> {
        self.document().map(|document| labels::read(&document, self.page_count())).unwrap_or_default()
    }

    /// The links on all pages, in reading order.
    pub fn links(&self) -> Result<Vec<PageLink>> {
        let document = self.document()?;
        let pages = document.page_iter().enumerate().zip(self.spaces());
        Ok(pages.flat_map(|(page, space)| links::read(&document, page, &space)).collect())
    }

    /// Whether saving would silently drop the file's encryption.
    pub fn is_encrypted(&self) -> bool {
        self.document().map_or(true, |document| document.was_encrypted() || document.is_encrypted())
    }

    /// Whether the owner of the file lets people copy its text.
    pub fn allows_copying(&self) -> bool {
        let Ok(document) = self.document() else { return false };
        let state = document.encryption_state.as_ref();
        state.is_none_or(|state| state.permissions().contains(lopdf::Permissions::COPYABLE))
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
