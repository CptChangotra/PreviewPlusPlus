//! One book: its cover, title and author, and the first chapter that says what it is like.
//!
//! Swift: EPUBFilePreview.swift

use crate::{Result, frame::Page};
use base64::{Engine, engine::general_purpose::STANDARD};
use epub::EpubFile;
use highlight::escaped;
use model::book::{Palette, Theme};
use regex::Regex;
use std::path::Path;

/// Books open with these, and none of them says anything about the book.
const FRONT_MATTER: &str =
    r#"epub:type\s*=\s*["'][^"']*(cover|titlepage|copyright-page|dedication|toc|colophon|imprint|epigraph)"#;
/// How many chapters are looked at.
const MOST_CHAPTERS: usize = 20;
/// Letters that a real chapter has at least, on the whole and between two links.
const ENOUGH: usize = 1500;
const BETWEEN_LINKS: usize = 200;
/// Larger covers are left out.
const MOST_COVER_BYTES: usize = 8 * 1024 * 1024;

pub fn page(path: &Path, is_dark: bool) -> Result<String> {
    let palette = Theme::Auto.palette(is_dark);
    let mut book = EpubFile::open(path)?;
    let title = match book.book.title.trim() {
        "" => path.file_stem().unwrap_or_default().to_string_lossy().into_owned(),
        title => title.to_owned(),
    };
    let author = book.book.author.as_ref().map(|author| format!("<p>{}</p>", escaped(author))).unwrap_or_default();
    let cover = cover(&mut book).map(|address| format!("<img class=\"cover\" alt=\"Cover\" src=\"{address}\">"));
    let chapter = first_real_chapter(&mut book).ok_or(epub::EpubError::Unreadable)?;
    let chapter = STANDARD.encode(book.whole_chapter(&chapter, &chapter_style(&palette))?);
    let body = format!(
        "<body class=\"book\" style=\"background:{}\"><header>{}<div><h1>{}</h1>{author}</div></header>\
         <iframe title=\"Chapter\" sandbox=\"\" src=\"data:application/xhtml+xml;charset=utf-8;base64,{chapter}\">\
         </iframe></body>",
        palette.background,
        cover.unwrap_or_default(),
        escaped(&title)
    );
    Ok(Page { title: &title, is_dark, body, scripts: Vec::new() }.html())
}

fn cover(book: &mut EpubFile) -> Option<String> {
    let path = book.cover.clone()?;
    let kind = match path.rsplit('.').next()?.to_lowercase().as_str() {
        "png" => "png",
        "gif" => "gif",
        "webp" => "webp",
        "svg" => "svg+xml",
        _ => "jpeg",
    };
    let bytes = book.file(&path).ok().filter(|bytes| bytes.len() <= MOST_COVER_BYTES)?;
    Some(format!("data:image/{kind};base64,{}", STANDARD.encode(bytes)))
}

fn first_real_chapter(book: &mut EpubFile) -> Option<String> {
    let front_matter = Regex::new(FRONT_MATTER).ok()?;
    let mut best = None;
    let chapters: Vec<String> = book.book.chapters.iter().map(|chapter| chapter.href.clone()).collect();
    for (index, path) in chapters.into_iter().enumerate().take(MOST_CHAPTERS) {
        let Ok(bytes) = book.file(&path) else { continue };
        let source = String::from_utf8_lossy(&bytes);
        let start = &source[..source.floor_char_boundary(4096)];
        let letters = if front_matter.is_match(start) {
            0
        } else {
            let text = book.chapter_text(index).unwrap_or_default();
            text.chars().filter(|letter| !letter.is_whitespace()).count()
        };
        // With a link every few words, it is a table of contents.
        let links = source.matches("<a ").count();
        if letters >= ENOUGH && letters / (links + 1) >= BETWEEN_LINKS {
            return Some(path);
        }
        if best.as_ref().is_none_or(|(_, most)| letters > *most) {
            best = Some((path, letters));
        }
    }
    best.map(|(path, _)| path)
}

fn chapter_style(palette: &Palette) -> String {
    let Palette { text, link, .. } = palette;
    let (scheme, more) =
        if palette.is_dark { ("dark", "* { background-color: transparent !important; }") } else { ("light", "") };
    format!(
        "{more} :root {{ color-scheme: {scheme}; }}
        html, body {{ background: transparent !important; }}
        body {{ box-sizing: border-box !important; max-width: 720px !important; margin: 0 auto !important;
            padding: 24px 32px 48px !important; font-size: 17px; line-height: 1.5; }}
        body, p, div, span, li, blockquote, dd, dt, td, th, h1, h2, h3, h4, h5, h6 {{ color: {text} !important; }}
        a[href] {{ color: {link} !important; }}
        img, svg, video {{ max-width: 100% !important; }}
        img {{ height: auto; }}"
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs::File, io::Write};
    use zip::{ZipWriter, write::SimpleFileOptions};

    const PACKAGE: &str = r#"<package xmlns:dc="x"><metadata><dc:title>Sand &amp; Sea</dc:title><dc:creator>Ada</dc:creator>
        <meta name="cover" content="pic"/></metadata><manifest><item id="pic" href="sea.png"/>
        <item id="a" href="title.xhtml"/><item id="b" href="text/one.xhtml"/></manifest>
        <spine><itemref idref="a"/><itemref idref="b"/></spine></package>"#;

    #[test]
    fn a_book_shows_its_first_real_chapter_with_everything_in_it() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("book.epub");
        let mut zip = ZipWriter::new(File::create(&path).unwrap());
        let words = "Waves come and go. ".repeat(100);
        let chapter = format!(
            "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><link rel=\"stylesheet\" href=\"../book.css\"/>\
             <script>bad()</script></head><body><img src=\"../sea.png\"/><a href=\"https://example.org\">out</a>\
             <a href=\"one.xhtml#end\">down</a><p id=\"end\">{words}</p></body></html>"
        );
        for (name, text) in [
            ("META-INF/container.xml", r#"<container><rootfile full-path="OPS/book.opf"/></container>"#),
            ("OPS/book.opf", PACKAGE),
            ("OPS/title.xhtml", "<html><body epub:type=\"titlepage\">Sand and Sea</body></html>"),
            ("OPS/text/one.xhtml", &chapter),
            ("OPS/book.css", "p { color: red; } @font-face { src: url('sea.png'); }"),
            ("OPS/sea.png", "picture"),
        ] {
            zip.start_file(name, SimpleFileOptions::default()).unwrap();
            zip.write_all(text.as_bytes()).unwrap();
        }
        zip.finish().unwrap();

        let html = page(&path, false).unwrap();
        assert!(html.contains("<h1>Sand &amp; Sea</h1><p>Ada</p>"));
        assert!(html.contains("<img class=\"cover\" alt=\"Cover\" src=\"data:image/png;base64,cGljdHVyZQ==\">"));
        let chapter = html.split_once("xhtml+xml;charset=utf-8;base64,").unwrap().1.split_once('"').unwrap().0;
        let chapter = String::from_utf8(STANDARD.decode(chapter).unwrap()).unwrap();
        assert!(chapter.contains("Waves come and go.") && !chapter.contains("bad()"));
        assert!(chapter.contains("<img src=\"data:image/png;base64,cGljdHVyZQ==\"/>"));
        assert!(chapter.contains("<a>out</a>") && chapter.contains("<a href=\"#end\">down</a>"));
        assert!(
            chapter.contains("url(&quot;data:image/png;base64,cGljdHVyZQ==&quot;)")
                && chapter.contains("max-width: 720px")
        );
    }
}
