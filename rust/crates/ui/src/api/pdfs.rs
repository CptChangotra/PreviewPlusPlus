use super::{
    Project, Result, encode,
    request::{get, post},
};
use model::{
    document::FileVersion,
    file::FileOperationResult,
    pdf::{Annotation, PageLink, PageMatch, PdfEditRequest, PdfInfo, RedactionRequest, TextLine},
};

impl Project {
    pub async fn pdf_info(self, path: &str) -> Result<PdfInfo> {
        get(&self.about("pdf/info", path)).await
    }

    pub async fn pdf_text(self, path: &str, page: usize) -> Result<Vec<TextLine>> {
        get(&format!("{}&page={page}", self.about("pdf/text", path))).await
    }

    pub async fn pdf_links(self, path: &str, page: usize) -> Result<Vec<PageLink>> {
        get(&format!("{}&page={page}", self.about("pdf/links", path))).await
    }

    pub async fn pdf_search(self, path: &str, query: &str) -> Result<Vec<PageMatch>> {
        get(&format!("{}&query={}", self.about("pdf/search", path), encode(query))).await
    }

    pub async fn annotations(self, path: &str) -> Result<Vec<Annotation>> {
        get(&self.about("pdf/annotations", path)).await
    }

    pub async fn edit_pdf(self, path: &str, request: &PdfEditRequest) -> Result<PdfInfo> {
        post(&self.about("pdf/edit", path), request).await
    }

    pub async fn undo_pdf(self, path: &str, base: &FileVersion) -> Result<PdfInfo> {
        post(&self.about("pdf/undo", path), base).await
    }

    pub async fn redo_pdf(self, path: &str, base: &FileVersion) -> Result<PdfInfo> {
        post(&self.about("pdf/redo", path), base).await
    }

    pub async fn redact(self, path: &str, request: &RedactionRequest) -> Result<FileOperationResult> {
        post(&self.about("pdf/redact", path), request).await
    }

    pub async fn recognize(self, path: &str, page: usize) -> Result<Vec<TextLine>> {
        post(&format!("{}&page={page}", self.about("pdf/recognize", path)), &()).await
    }

    /// The version in the address lets the browser keep the picture for as long as it is right.
    pub fn page_url(self, path: &str, page: usize, scale: f64, dark: bool, version: &FileVersion) -> String {
        format!("{}&page={page}&scale={scale}&dark={dark}&version={}", self.about("pdf/page", path), version.0)
    }
}
