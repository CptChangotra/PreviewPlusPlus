use crate::support::TestApp;
use axum::http::{StatusCode, header};
use model::epub::Book;
use std::io::{Cursor, Write};
use zip::{ZipWriter, write::SimpleFileOptions};

fn book() -> Vec<u8> {
    let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
    for (name, text) in [
        ("META-INF/container.xml", r#"<container><rootfile full-path="O/b.opf"/></container>"#),
        ("O/b.opf", r#"<package><title>T</title><item id="a" href="t/1.xhtml"/><itemref idref="a"/></package>"#),
        ("O/t/1.xhtml", "<html><body><p>Hi</p></body></html>"),
    ] {
        zip.start_file(name, SimpleFileOptions::default()).unwrap();
        zip.write_all(text.as_bytes()).unwrap();
    }
    zip.finish().unwrap().into_inner()
}

#[tokio::test]
async fn chapters_are_served_without_scripts_or_network() {
    let app = TestApp::start().await;
    app.write("shelf/my book.epub", book());
    let info: Book = app.get(&app.at("book/info?path=shelf/my%20book.epub")).await.json();
    assert_eq!(info.chapters[0].href, "O/t/1.xhtml");
    let chapter = app.get(&app.at("book/files/shelf%2Fmy%20book.epub/O/t/1.xhtml")).await;
    assert!(chapter.text().contains("Hi"), "{}", chapter.text());
    assert!(chapter.header(header::CONTENT_SECURITY_POLICY).starts_with("default-src 'none'"));
    assert_eq!(app.get(&app.at("book/files/..%2Fx.epub/O/t/1.xhtml")).await.status, StatusCode::FORBIDDEN);
}
