//! Rich text, and pictures that browsers do not know.

use crate::support::TestApp;
use axum::http::{StatusCode, header};
use model::{
    document::DocumentKind,
    file::{FileOperation, SaveText, TextFile},
    search::{Place, SearchStage},
};

const RICH: &str =
    r"{\rtf1\ansi{\fonttbl{\f0 Helvetica;}}{\colortbl;\red255\green0\blue0;}\f0\b Hello\b0\par \cf1 world}";

#[tokio::test]
async fn rich_text_is_searched_as_people_read_it() {
    let app = TestApp::start().await;
    app.write("New.rtf", RICH);
    let rich = SearchStage::Texts(DocumentKind::Rtf);
    let found = app.find("world", rich.clone()).await;
    assert_eq!((found.hits[0].place, found.hits[0].range.clone()), (Some(Place::Line(1)), 6..11));
    assert!(app.find("fonttbl", rich).await.hits.is_empty());
}

#[tokio::test]
async fn rich_text_is_made_and_saved_as_its_source() {
    let app = TestApp::start().await;
    let create = FileOperation::CreateFile { parent: String::new(), name: "New.rtf".to_owned() };
    assert_eq!(app.post(&app.at("files"), &create).await.status, StatusCode::OK);
    let file: TextFile = app.get(&app.at("text?path=New.rtf")).await.json();
    assert_eq!(rtf::read(&file.text).unwrap().text, "");

    let save = SaveText { text: RICH.to_owned(), base: Some(file.version) };
    assert_eq!(app.put(&app.at("text?path=New.rtf"), &save).await.status, StatusCode::OK);
    assert_eq!(std::fs::read_to_string(app.documents.join("New.rtf")).unwrap(), RICH);
}

#[tokio::test]
async fn scans_are_shown_as_pictures_that_browsers_know() {
    let app = TestApp::start().await;
    let mut tiff = std::io::Cursor::new(Vec::new());
    image::RgbImage::from_pixel(3, 2, image::Rgb([9, 9, 9])).write_to(&mut tiff, image::ImageFormat::Tiff).unwrap();
    std::fs::write(app.documents.join("Scan.tiff"), tiff.get_ref()).unwrap();

    let shown = app.get(&app.at("raw?path=Scan.tiff")).await;
    assert_eq!(shown.header(header::CONTENT_TYPE), "image/png");
    assert!(shown.body.starts_with(b"\x89PNG"));
    let file = app.get(&app.at("raw?path=Scan.tiff&download=true")).await;
    assert_eq!((file.header(header::CONTENT_TYPE), &file.body[..]), ("image/tiff", &tiff.get_ref()[..]));

    app.write("Broken.tiff", "nothing");
    assert_eq!(app.get(&app.at("raw?path=Broken.tiff")).await.status, StatusCode::UNPROCESSABLE_ENTITY);
}
