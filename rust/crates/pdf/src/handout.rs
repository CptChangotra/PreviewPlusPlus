//! A plain PDF with some text, for the practice files of the tour.

use crate::{Result, create::finish};
use lopdf::{Document, ObjectId, Stream, dictionary};
use std::fmt::Write;

/// The pages, each with a title and its lines. An empty line separates paragraphs.
/// Every PDF viewer has the font, which is why nothing is embedded.
pub fn handout(pages: &[(&str, &[&str])]) -> Result<Vec<u8>> {
    let mut document = Document::with_version("1.7");
    let [plain, bold] = ["Helvetica", "Helvetica-Bold"].map(|name| {
        document.add_object(dictionary! {
            "Type" => "Font",
            "Subtype" => "Type1",
            "BaseFont" => name,
            "Encoding" => "WinAnsiEncoding",
        })
    });
    let pages = pages.iter().map(|(title, lines)| page(&mut document, title, lines, [plain, bold])).collect();
    finish(document, pages)
}

fn page(document: &mut Document, title: &str, lines: &[&str], [plain, bold]: [ObjectId; 2]) -> ObjectId {
    let mut text = format!("BT /B 28 Tf 64 743 Td ({}) Tj ET\nBT /P 16 Tf 19 TL 64 675 Td\n", escaped(title));
    for line in lines {
        let _ = writeln!(text, "({}) Tj T*", escaped(line));
    }
    text.push_str("ET");
    let content = document.add_object(Stream::new(dictionary! {}, text.into_bytes()));
    document.add_object(dictionary! {
        "Type" => "Page",
        "MediaBox" => vec![0.into(), 0.into(), 595.into(), 842.into()],
        "Resources" => dictionary! { "Font" => dictionary! { "P" => plain, "B" => bold } },
        "Contents" => content,
    })
}

fn escaped(text: &str) -> String {
    text.replace('\\', r"\\").replace('(', r"\(").replace(')', r"\)")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::PdfFile;

    #[test]
    fn its_text_can_be_read() {
        let bytes = handout(&[("One", &["First (line)", "", "Second"]), ("Two", &["Other"])]).unwrap();
        let file = PdfFile::open(bytes.into()).unwrap();
        assert_eq!(file.page_count(), 2);
        let lines: Vec<String> = file.text(0).unwrap().into_iter().map(|line| line.text().trim().to_owned()).collect();
        assert_eq!(lines, ["One", "First (line)", "Second"]);
    }
}
