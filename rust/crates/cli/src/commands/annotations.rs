use crate::failure::Unsupported;
use model::document::DocumentKind;
use pdf::PdfFile;
use serde_json::json;
use std::{path::Path, sync::Arc};

pub fn run(file: &Path) -> anyhow::Result<()> {
    let (folder, name) = super::locate(file)?;
    if DocumentKind::detect(&name) != Some(DocumentKind::Pdf) {
        return Err(Unsupported("Only PDFs have annotations.").into());
    }
    let file = PdfFile::open(Arc::new(library::read_bytes(&folder, &name)?))?;
    let annotations = file.annotations()?;
    let listed = annotations.iter().map(|annotation| {
        json!({
            "page": annotation.page + 1,
            "type": annotation.shape.label(),
            "text": annotation.shape.text(),
            "bounds": annotation.bounds,
        })
    });
    super::print(&listed.collect())
}
