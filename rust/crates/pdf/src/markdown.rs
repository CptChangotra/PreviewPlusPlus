//! PDFs to Markdown and back (Swift: MarkdownPDFConversion.swift).
//!
//! PDFs made from a note carry its Markdown as a keyword, so nothing is lost on the way.

use crate::{PdfFile, Result, edit::save};
use base64::{Engine, prelude::BASE64_STANDARD};
use lopdf::{Object, decode_text_string, dictionary, text_string};

const MARKER: &str = "PreviewPlusPlusMarkdown:v1:";

/// The same file, which now remembers the note it was made from.
pub fn remember(file: &PdfFile, markdown: &str) -> Result<Vec<u8>> {
    let mut document = file.document()?;
    let keyword = text_string(&format!("{MARKER}{}", BASE64_STANDARD.encode(markdown)));
    let info = document.trailer.get(b"Info").and_then(Object::as_reference);
    match info.and_then(|id| document.get_dictionary_mut(id)) {
        Ok(info) => info.set("Keywords", keyword),
        Err(_) => {
            let info = document.add_object(dictionary! { "Keywords" => keyword });
            document.trailer.set("Info", info);
        }
    }
    save(document)
}

/// The note that a PDF was made from.
pub fn remembered(file: &PdfFile) -> Option<String> {
    let document = file.document().ok()?;
    let info = document.trailer.get_deref(b"Info", &document).ok()?.as_dict().ok()?;
    let keywords = decode_text_string(info.get_deref(b"Keywords", &document).ok()?).ok()?;
    let mut keywords = keywords.split(|char: char| char == ',' || char.is_whitespace());
    let encoded = keywords.find_map(|keyword| keyword.trim_matches('"').strip_prefix(MARKER))?;
    String::from_utf8(BASE64_STANDARD.decode(encoded).ok()?).ok()
}

/// Turns the text of pages, one string each, into Markdown.
pub fn from_pages(pages: &[String]) -> String {
    let page = |page: &String| page.split('\n').map(line).collect::<Vec<_>>().join("\n");
    pages.iter().map(page).collect::<Vec<_>>().join("\n\n")
}

/// Bullets become the ones that Markdown knows.
fn line(line: &str) -> String {
    let words = line.trim_start().strip_prefix(['•', '◦', '▪']);
    match words {
        Some(words) if words.starts_with(char::is_whitespace) => format!("- {}", words.trim_start()),
        _ => line.trim_end_matches('\r').to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::create;
    use model::pdf::PageStyle;
    use std::sync::Arc;

    #[test]
    fn a_note_survives_the_way_through_a_pdf() {
        let open = |bytes| PdfFile::open(Arc::new(bytes)).unwrap();
        let blank = open(create::blank(PageStyle::Blank).unwrap());
        assert_eq!(remembered(&blank), None);
        let note = "# Übung\n\n- $a, b$\n";
        let kept = open(remember(&blank, note).unwrap());
        assert_eq!(remembered(&kept).as_deref(), Some(note));
        let changed = open(remember(&kept, "new").unwrap());
        assert_eq!(remembered(&changed).as_deref(), Some("new"));
    }

    #[test]
    fn bullets_become_lists() {
        let pages = ["Title\n • one\n▪  two\n•three".to_owned(), "next".to_owned()];
        assert_eq!(from_pages(&pages), "Title\n- one\n- two\n•three\n\nnext");
    }
}
