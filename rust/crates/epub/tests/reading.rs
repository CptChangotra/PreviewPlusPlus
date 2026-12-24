use epub::EpubFile;
use find::Pattern;
use model::{book::BookMatch, search::FindOptions};
use std::{fs::File, io::Write};
use zip::{ZipWriter, write::SimpleFileOptions};

const CONTAINER: &str = r#"<container><rootfiles><rootfile full-path="OEBPS/book.opf"/></rootfiles></container>"#;

fn book(package: &str, contents: (&str, &str)) -> (tempfile::TempDir, EpubFile) {
    let folder = tempfile::tempdir().unwrap();
    let path = folder.path().join("book.epub");
    let mut zip = ZipWriter::new(File::create(&path).unwrap());
    let chapter = "<html><head><title>x</title></head><body><h1>One</h1><p>Hello&nbsp;<b>big</b>\nworld &amp; co</p></body></html>";
    for (name, text) in [
        ("META-INF/container.xml", CONTAINER),
        ("OEBPS/book.opf", package),
        (contents.0, contents.1),
        ("OEBPS/text/one.xhtml", chapter),
        ("OEBPS/text/two.xhtml", "<html><body><p>Second</p></body></html>"),
    ] {
        zip.start_file(name, SimpleFileOptions::default()).unwrap();
        zip.write_all(text.as_bytes()).unwrap();
    }
    zip.finish().unwrap();
    let book = EpubFile::open(&path).unwrap();
    (folder, book)
}

fn package(contents_item: &str) -> String {
    format!(
        r#"<package xmlns:dc="x"><metadata><dc:title>A &amp; B</dc:title><dc:creator>Ada</dc:creator></metadata>
        <manifest>{contents_item}<item id="c1" href="text/one.xhtml"/><item id="c2" href="text/two.xhtml"/></manifest>
        <spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>"#
    )
}

#[test]
fn reads_epub_3() {
    let item = r#"<item id="nav" href="nav.xhtml" properties="nav"/>"#;
    let nav = r#"<nav><ol><li><a href="text/one.xhtml#top">First <i>chapter</i></a></li></ol></nav>"#;
    let (_folder, mut file) = book(&package(item), ("OEBPS/nav.xhtml", nav));
    assert_eq!((file.book.title.as_str(), file.book.author.as_deref()), ("A & B", Some("Ada")));
    let titles: Vec<_> = file.book.chapters.iter().map(|c| c.title.as_str()).collect();
    assert_eq!(titles, ["First chapter", "Section 2"]);
    assert_eq!(file.chapter_text(0).unwrap(), "One\nHello big world & co");
    let pattern = Pattern::new("BIG WORLD", FindOptions::default()).unwrap().unwrap();
    assert_eq!(file.find(&pattern, 10), [BookMatch { chapter: 0, words: "big world".into(), nth: 0 }]);
    assert!(file.file("OEBPS/none.png").is_err());
}

#[test]
fn reads_epub_2() {
    let item = r#"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#;
    let ncx = r#"<ncx><navMap><navPoint><navLabel><text>Zwei</text></navLabel><content src="text/two.xhtml"/></navPoint></navMap></ncx>"#;
    let (_folder, file) = book(&package(item), ("OEBPS/toc.ncx", ncx));
    assert_eq!(file.book.chapters[1].title, "Zwei");
}
