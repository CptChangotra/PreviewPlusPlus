//! Small PDFs to test with.

use lopdf::{Dictionary, Document, Object, Stream, dictionary};
use model::pdf::PdfEdit;
use pdf::PdfFile;
use std::sync::Arc;

/// One A5-like page per text, 400 by 600 points, with the text near the top.
pub fn document(texts: &[&str], page_entries: impl Fn() -> Dictionary) -> PdfFile {
    let mut document = Document::with_version("1.7");
    let root = document.new_object_id();
    let font = document.add_object(dictionary! { "Type" => "Font", "Subtype" => "Type1", "BaseFont" => "Helvetica" });
    let pages: Vec<Object> = texts
        .iter()
        .map(|text| {
            let content = format!("BT /F 20 Tf 50 500 Td ({text}) Tj ET");
            let content = document.add_object(Stream::new(dictionary! {}, content.into_bytes()));
            let mut page = dictionary! { "Type" => "Page", "Parent" => root, "Contents" => content };
            page.extend(&page_entries());
            document.add_object(page).into()
        })
        .collect();
    // Size and fonts are inherited, as in many real files.
    document.set_object(
        root,
        dictionary! {
            "Type" => "Pages",
            "Count" => pages.len() as i64,
            "Kids" => pages,
            "MediaBox" => vec![0.into(), 0.into(), 400.into(), 600.into()],
            "Resources" => dictionary! { "Font" => dictionary! { "F" => font } },
        },
    );
    let catalog = document.add_object(dictionary! { "Type" => "Catalog", "Pages" => root });
    document.trailer.set("Root", catalog);
    let mut bytes = Vec::new();
    document.save_to(&mut bytes).unwrap();
    open(bytes)
}

pub fn plain(texts: &[&str]) -> PdfFile {
    document(texts, Dictionary::new)
}

pub fn open(bytes: Vec<u8>) -> PdfFile {
    PdfFile::open(Arc::new(bytes)).unwrap()
}

pub fn edited(file: &PdfFile, edit: PdfEdit) -> PdfFile {
    open(pdf::edit::apply(file, &edit, None).unwrap())
}

pub fn page_texts(file: &PdfFile) -> Vec<String> {
    (0..file.page_count())
        .map(|page| file.text(page).unwrap().iter().map(|line| line.text()).collect::<Vec<_>>().join("\n"))
        .collect()
}

/// The colour at a point in page space.
pub fn color_at(file: &PdfFile, page: usize, x: f64, y: f64) -> [u8; 3] {
    let image = file.render(page, pdf::RenderOptions { scale: 2.0, dark: false }).unwrap();
    let start = ((y * 2.0) as usize * image.width as usize + (x * 2.0) as usize) * 4;
    [image.pixels[start], image.pixels[start + 1], image.pixels[start + 2]]
}
