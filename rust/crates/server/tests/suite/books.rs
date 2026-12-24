use crate::support::TestApp;
use axum::http::{StatusCode, header};
use model::{
    book::{Book, BookMark, BookMatch, BookMemory, BookState, MarkKind},
    file::FileOperation,
    pdf::InkColor,
};
use std::io::{Cursor, Write};
use uuid::Uuid;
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

#[tokio::test]
async fn a_book_is_remembered_wherever_it_moves() {
    let app = TestApp::start().await;
    app.write("a.epub", book());
    assert_eq!(app.get(&app.at("book/memory?path=a.epub")).await.json::<BookMemory>(), BookMemory::default());
    let state = BookState { zoom: Some(1.4), ..Default::default() };
    app.put(&app.at("book/memory?path=a.epub"), &state).await;
    let mark = BookMark {
        id: Uuid::new_v4(),
        chapter: 0,
        start: "epubcfi(/4!0/0:0)".into(),
        end: "epubcfi(/4!0/0:2)".into(),
        quote: "Hi".into(),
        kind: MarkKind::Highlight,
        color: InkColor::Green,
        note: None,
        created: 1,
    };
    app.put(&app.at("book/marks?path=a.epub"), &mark).await;
    let rename = FileOperation::Rename { path: "a.epub".into(), name: "b".into() };
    app.post(&app.at("files"), &rename).await;
    let memory: BookMemory = app.get(&app.at("book/memory?path=b.epub")).await.json();
    assert_eq!(memory, BookMemory { state: Some(state), marks: vec![mark.clone()] });
    app.delete(&app.at(&format!("book/marks?id={}", mark.id)), &()).await;
    assert!(app.get(&app.at("book/memory?path=b.epub")).await.json::<BookMemory>().marks.is_empty());
}

#[tokio::test]
async fn words_are_found_in_every_chapter() {
    let app = TestApp::start().await;
    app.write("a.epub", book());
    let options = "match_case=false&whole_word=false&relaxed=false";
    let found = app.get(&app.at(&format!("book/search?path=a.epub&query=hi&regex=false&{options}"))).await;
    assert_eq!(found.json::<Vec<BookMatch>>(), [BookMatch { chapter: 0, words: "Hi".into(), nth: 0 }]);
    let wrong = app.get(&app.at(&format!("book/search?path=a.epub&query=(&regex=true&{options}"))).await;
    assert_eq!(wrong.status, StatusCode::BAD_REQUEST);
}
