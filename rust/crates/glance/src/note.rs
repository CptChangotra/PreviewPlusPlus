//! One note. Formulas and diagrams are drawn once the text is there.
//!
//! Swift: MarkdownFilePreview.swift

use crate::{
    Result,
    frame::{Page, name_of},
};
use encoding_rs::{Encoding, WINDOWS_1252};
use markdown::{RenderStyle, Resolver};
use std::{fs::File, io::Read, path::Path};

/// Long enough for real notes, short enough that a huge file still opens at once.
const MOST_BYTES: usize = 512_000;

const CUT: &str = "<hr><p class=\"preview-end\"><em>This preview stops here. Open the file to read the rest.</em></p>";

const TYPESET: &str = include_str!("../../ui/js/typeset.js");
const BEFORE: &str = include_str!("assets/before.js");
const AFTER: &str = include_str!("assets/after.js");

const MATH: &str = "/vendor/mathjax-tex-svg.js";
const DIAGRAMS: &str = "/vendor/mermaid.min.js";

pub fn page(path: &Path, is_dark: bool, script: impl Fn(&str) -> Option<String>) -> Result<String> {
    let (text, is_cut) = read(path)?;
    let name = name_of(path);
    let style = RenderStyle { is_alone: true, ..RenderStyle::default() };
    let mut html = markdown::render(&text, &name, &Nothing, style).html;
    if is_cut {
        html.push_str(CUT);
    }
    let mut scripts = Vec::new();
    let has = |sign: &str| html.contains(sign);
    for (path, is_needed) in [(MATH, has("math-inline") || has("math-display")), (DIAGRAMS, has("class=\"diagram"))] {
        if let Some(code) = script(path).filter(|_| is_needed) {
            scripts.push(("text/javascript", path, code));
        }
    }
    scripts.insert(0, ("text/javascript", "", BEFORE.to_owned()));
    scripts.push(("module", "", format!("{TYPESET}\n{AFTER}")));
    let body = format!("<body class=\"note\"><article class=\"note-page rendered\">{html}</article></body>");
    Ok(Page { title: &name, is_dark, body, scripts }.html())
}

/// The preview knows of no other files.
struct Nothing;

impl Resolver for Nothing {
    fn resolve(&self, _: &str, _: bool) -> Option<String> {
        None
    }

    fn file_url(&self, _: &str) -> String {
        String::new()
    }

    fn pdf_page_url(&self, _: &str, _: usize) -> String {
        String::new()
    }
}

/// The text, and whether there is more of it.
fn read(path: &Path) -> Result<(String, bool)> {
    let mut bytes = Vec::new();
    File::open(path)?.take(MOST_BYTES as u64 + 1).read_to_end(&mut bytes)?;
    let is_cut = bytes.len() > MOST_BYTES;
    bytes.truncate(MOST_BYTES);
    Ok((decoded(&bytes, is_cut), is_cut))
}

fn decoded(bytes: &[u8], is_cut: bool) -> String {
    if let Some((encoding, _)) = Encoding::for_bom(bytes) {
        return encoding.decode(bytes).0.into_owned();
    }
    match std::str::from_utf8(bytes) {
        Ok(text) => text.to_owned(),
        // The cut may be in the middle of a letter.
        Err(error) if is_cut && error.error_len().is_none() => {
            String::from_utf8_lossy(&bytes[..error.valid_up_to()]).into_owned()
        }
        Err(_) => WINDOWS_1252.decode(bytes).0.into_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(text: &[u8]) -> String {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("Note <1>.md");
        std::fs::write(&path, text).unwrap();
        page(&path, true, |path| Some(format!("library({path:?}) // </script>"))).unwrap()
    }

    #[test]
    fn a_note_is_one_page() {
        let html = shown(b"# Title\n\n![a](pictures/one%20two.png) [link](https://example.org)");
        assert!(html.contains("data-theme=\"dark\"") && html.contains("<title>Note &lt;1&gt;.md</title>"));
        assert!(html.contains("🖼 one two.png") && !html.contains("<img "));
        assert!(!html.contains("library("), "no formulas, no diagrams");
    }

    #[test]
    fn libraries_come_only_with_what_they_draw() {
        let html = shown(b"$x^2$");
        assert!(html.contains("library(\"/vendor/mathjax-tex-svg.js\") // <\\/script>"));
        assert!(!html.contains("library(\"/vendor/mermaid"));
        assert!(shown(b"```mermaid\ngraph TD\n```").contains("library(\"/vendor/mermaid"));
    }

    #[test]
    fn long_and_foreign_notes_are_readable() {
        let long = "ä".repeat(MOST_BYTES);
        assert!(shown(format!("x{long}").as_bytes()).contains("This preview stops here."));
        assert!(shown(b"gr\xfc\xdfe").contains("grüße") && shown(b"\xff\xfeh\0i\0").contains("hi"));
    }

    #[test]
    fn scripts_in_a_note_never_run() {
        let html = shown(b"<script nonce=\"own\">bad()</script><img src=x onerror=bad()>\n\ntext");
        assert!(!html.contains("bad()"));
    }
}
