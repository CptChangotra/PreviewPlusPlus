use super::{
    Project, Result, encode,
    request::{finding, get, post},
};
use model::{
    document::FileVersion,
    file::FileOperationResult,
    pdf::{Annotation, ExportRequest, PageLink, PageMatches, PdfEditRequest, PdfInfo, TextLine},
    search::FindOptions,
};

impl Project {
    pub async fn pdf_info(self, path: &str) -> Result<PdfInfo> {
        get(&self.about("pdf/info", path)).await
    }

    pub async fn pdf_text(self, path: &str, page: usize) -> Result<Vec<TextLine>> {
        get(&format!("{}&page={page}", self.about("pdf/text", path))).await
    }

    pub async fn pdf_links(self, path: &str) -> Result<Vec<PageLink>> {
        get(&self.about("pdf/links", path)).await
    }

    /// `scan` reads one scanned page first, and looks only there.
    pub async fn pdf_search(
        self,
        path: &str,
        query: &str,
        options: FindOptions,
        scan: Option<usize>,
    ) -> Result<PageMatches> {
        let scan = scan.map(|page| format!("&scan={page}")).unwrap_or_default();
        get(&format!("{}&{}{scan}", self.about("pdf/search", path), finding(query, options))).await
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

    /// Writes a new file made from the PDF.
    pub async fn export_pdf(self, path: &str, request: &ExportRequest) -> Result<FileOperationResult> {
        post(&self.about("pdf/export", path), request).await
    }

    pub async fn recognize(self, path: &str, page: usize) -> Result<Vec<TextLine>> {
        post(&format!("{}&page={page}", self.about("pdf/recognize", path)), &()).await
    }

    /// The version in the address lets the browser keep the picture for as long as it is right.
    /// `missing` are annotations that it does not show.
    pub fn page_url(
        self,
        path: &str,
        page: usize,
        scale: f64,
        dark: bool,
        version: &FileVersion,
        missing: &[String],
    ) -> String {
        let address = self.about("pdf/page", path);
        let without =
            if missing.is_empty() { String::new() } else { format!("&without={}", encode(&missing.join("\n"))) };
        format!("{address}&page={page}&scale={scale}&dark={dark}&version={}{without}", version.0)
    }

    /// The whole picture of an annotation that is one.
    pub fn picture_url(self, path: &str, id: &str, version: &FileVersion) -> String {
        format!("{}&id={}&version={}", self.about("pdf/picture", path), encode(id), version.0)
    }
}
