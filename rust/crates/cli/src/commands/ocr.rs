use crate::failure::Unsupported;
use anyhow::Context;
use model::{document::DocumentKind, pdf::TextLine};
use pdf::{PdfFile, RenderOptions};
use serde_json::json;
use std::{io::Cursor, path::Path, sync::Arc};

/// Pixels per point, about 300 dpi.
const SCALE: f32 = 4.0;

pub fn run(file: &Path) -> anyhow::Result<()> {
    let (folder, name) = super::locate(file)?;
    let bytes = library::read_bytes(&folder, &name)?;
    let pages = match DocumentKind::detect(&name) {
        Some(DocumentKind::Pdf) => {
            let file = PdfFile::open(Arc::new(bytes))?;
            let options = RenderOptions { scale: SCALE, dark: false };
            let read =
                |page| anyhow::Ok(text(&ocr::recognize(&file.render(page, options)?.to_png(), f64::from(SCALE))?));
            (0..file.page_count()).map(read).collect::<anyhow::Result<Vec<_>>>()?
        }
        Some(DocumentKind::Image) => {
            // Tesseract does not read every format the app does, but it always reads PNG.
            let mut png = Vec::new();
            let picture =
                image::load_from_memory(&pictures::readable(&name, bytes)?).context("The picture cannot be read")?;
            picture.write_to(&mut Cursor::new(&mut png), image::ImageFormat::Png)?;
            vec![text(&ocr::recognize(&png, f64::from(SCALE))?)]
        }
        _ => return Err(Unsupported("Only PDFs and pictures can be recognised.").into()),
    };
    super::print(&json!({ "path": folder.root().join(name), "text": pages.join("\n\n") }))
}

fn text(lines: &[TextLine]) -> String {
    lines.iter().map(TextLine::text).collect::<Vec<_>>().join("\n")
}
