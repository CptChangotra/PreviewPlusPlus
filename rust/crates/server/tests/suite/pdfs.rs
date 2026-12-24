use crate::support::TestApp;
use axum::http::{StatusCode, header};
use model::{
    ask::Excerpt,
    document::FileVersion,
    file::FileOperationResult,
    font::InstalledFont,
    pdf::{
        Annotation, AnnotationShape, ExportRequest, InkColor, NewSignature, PageStyle, PdfEdit, PdfEditRequest,
        PdfExport, PdfInfo, Rect, RedactionMark, SavedSignature, TextBoxStyle,
    },
};
use serde_json::json;

async fn with_pdf() -> (TestApp, PdfInfo) {
    let app = TestApp::start().await;
    app.post(&app.at("files"), &json!({ "op": "create_pdf", "parent": "", "name": "a" })).await;
    let info = app.get(&app.at("pdf/info?path=a.pdf")).await.json();
    (app, info)
}

fn text_box(base: &FileVersion) -> PdfEditRequest {
    let rect = Rect { x: 50.0, y: 60.0, width: 200.0, height: 40.0 };
    let shape = AnnotationShape::TextBox { rect, text: "Remember this".into(), style: TextBoxStyle::default() };
    let edit = PdfEdit::AddAnnotation { id: "box".into(), page: 0, color: InkColor::Blue, shape };
    PdfEditRequest { base: base.clone(), edit }
}

#[tokio::test]
async fn edits_are_saved_undone_and_redone() {
    let (app, before) = with_pdf().await;
    let edited: PdfInfo = app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&before.version)).await.json();
    assert!(edited.can_undo && !edited.can_redo && edited.version != before.version);
    let count = async || app.get(&app.at("pdf/annotations?path=a.pdf")).await.json::<Vec<Annotation>>().len();
    assert_eq!(count().await, 1);

    let undone: PdfInfo = app.post(&app.at("pdf/undo?path=a.pdf"), &edited.version).await.json();
    assert_eq!((undone.version.clone(), undone.can_undo, undone.can_redo), (before.version, false, true));
    assert_eq!(count().await, 0);
    let redone: PdfInfo = app.post(&app.at("pdf/redo?path=a.pdf"), &undone.version).await.json();
    assert_eq!(redone.version, edited.version);
}

#[tokio::test]
async fn edits_based_on_an_old_version_are_refused() {
    let (app, before) = with_pdf().await;
    app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&before.version)).await;
    assert_eq!(app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&before.version)).await.status, StatusCode::CONFLICT);
    let page = PdfEditRequest { base: before.version, edit: PdfEdit::InsertPage { at: 0, style: PageStyle::Grid } };
    assert_eq!(app.post(&app.at("pdf/edit?path=a.pdf"), &page).await.status, StatusCode::CONFLICT);
}

#[tokio::test]
async fn pages_are_pictures_that_browsers_may_keep() {
    let (app, info) = with_pdf().await;
    let address = |version: &str| app.at(&format!("pdf/page?path=a.pdf&page=0&scale=1&version={version}"));
    let page = app.get(&address(&info.version.0)).await;
    assert!(page.body.starts_with(b"\x89PNG"));
    assert!(page.header(header::CACHE_CONTROL).contains("immutable"));
    assert_eq!(app.get(&address("old")).await.header(header::CACHE_CONTROL), "no-cache");
    assert_eq!(app.get(&app.at("pdf/page?path=a.pdf&page=9&scale=1")).await.status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn redaction_writes_a_copy() {
    let (app, info) = with_pdf().await;
    let edited: PdfInfo = app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&info.version)).await.json();
    let rect = Rect { x: 40.0, y: 50.0, width: 300.0, height: 80.0 };
    let marks = PdfExport::Redacted(vec![RedactionMark { page: 0, rect }]);
    let copy: FileOperationResult = app.post(&app.at("pdf/export?path=a.pdf"), &export(&edited, marks)).await.json();
    assert_eq!(copy.path.as_deref(), Some("a-redacted.pdf"));
    let left: Vec<Annotation> = app.get(&app.at("pdf/annotations?path=a-redacted.pdf")).await.json();
    let original: Vec<Annotation> = app.get(&app.at("pdf/annotations?path=a.pdf")).await.json();
    assert_eq!((left.len(), original.len()), (0, 1));
}

#[tokio::test]
async fn extracted_pages_go_into_a_new_file() {
    let (app, info) = with_pdf().await;
    let edit = PdfEditRequest { base: info.version, edit: PdfEdit::InsertPage { at: 1, style: PageStyle::Blank } };
    let edited: PdfInfo = app.post(&app.at("pdf/edit?path=a.pdf"), &edit).await.json();
    let pages = export(&edited, PdfExport::Pages(vec![1]));
    let copy: FileOperationResult = app.post(&app.at("pdf/export?path=a.pdf"), &pages).await.json();
    assert_eq!(copy.path.as_deref(), Some("a (Extracted).pdf"));
    let extracted: PdfInfo = app.get(&app.at("pdf/info?path=a%20(Extracted).pdf")).await.json();
    let original: PdfInfo = app.get(&app.at("pdf/info?path=a.pdf")).await.json();
    assert_eq!((extracted.pages.len(), original.pages.len()), (1, 2));
}

#[tokio::test]
async fn a_question_comes_with_the_text_around_it() {
    let (app, before) = with_pdf().await;
    app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&before.version)).await;
    let excerpt = async |path| app.get(&app.at(&format!("excerpt?path={path}&place=0&limit=500"))).await;
    let found: Excerpt = excerpt("a.pdf").await.json();
    assert!(found.name.contains("PDF"), "{found:?}");
    app.write("a.md", "words");
    assert!(excerpt("a.md").await.status.is_client_error());
}

#[tokio::test]
async fn a_page_can_come_without_what_is_being_moved() {
    let (app, before) = with_pdf().await;
    let page = async |rest: &str| app.get(&app.at(&format!("pdf/page?path=a.pdf&page=0&scale=1{rest}"))).await.body;
    let empty = page("").await;
    app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&before.version)).await;
    let with_box = page("").await;
    assert_ne!(with_box, empty);
    assert_eq!(page("&without=box").await, empty);
    assert_eq!(page("&without=another").await, with_box);
    assert_eq!(app.get(&app.at("pdf/picture?path=a.pdf&id=box")).await.status, StatusCode::BAD_REQUEST);
}

/// Beside the original, under the name that is offered.
fn export(info: &PdfInfo, export: PdfExport) -> ExportRequest {
    ExportRequest { base: info.version.clone(), folder: String::new(), name: export.name_for("a.pdf"), export }
}

#[tokio::test]
async fn exports_go_where_the_user_wants_them() {
    let (app, before) = with_pdf().await;
    let edited: PdfInfo = app.post(&app.at("pdf/edit?path=a.pdf"), &text_box(&before.version)).await.json();
    let address = app.at("pdf/export?path=a.pdf");
    assert_eq!(app.post(&address, &export(&before, PdfExport::Flattened)).await.status, StatusCode::CONFLICT);
    let copy: FileOperationResult = app.post(&address, &export(&edited, PdfExport::Flattened)).await.json();
    assert_eq!(copy.path.as_deref(), Some("a-flattened.pdf"));
    let left: Vec<Annotation> = app.get(&app.at("pdf/annotations?path=a-flattened.pdf")).await.json();
    assert!(left.is_empty());

    // The original is never overwritten.
    let copy: FileOperationResult = app.post(&address, &export(&edited, PdfExport::Copy)).await.json();
    assert_eq!(copy.path.as_deref(), Some("a 2.pdf"));
    let same: Vec<Annotation> = app.get(&app.at("pdf/annotations?path=a%202.pdf")).await.json();
    assert_eq!(same.len(), 1);

    // Text boxes lie on top of the page. In the flattened copy they are a part of it.
    let flattened: PdfInfo = app.get(&app.at("pdf/info?path=a-flattened.pdf")).await.json();
    let request = ExportRequest { name: "Text".into(), ..export(&flattened, PdfExport::Markdown) };
    let address = app.at("pdf/export?path=a-flattened.pdf");
    let note: FileOperationResult = app.post(&address, &request).await.json();
    assert_eq!(note.path.as_deref(), Some("Text.md"));
    assert_eq!(app.read("Text.md").trim(), "Remember this");
}

#[tokio::test]
async fn signatures_are_kept_for_the_next_time() {
    let app = TestApp::start().await;
    let new = NewSignature { name: "My Signature".into(), png: "abc".into() };
    let saved: SavedSignature = app.post("/api/signatures", &new).await.json();
    assert_eq!(app.get("/api/signatures").await.json::<Vec<SavedSignature>>(), std::slice::from_ref(&saved));
    app.delete(&format!("/api/signatures/{}", saved.id), &()).await;
    assert!(app.get("/api/signatures").await.json::<Vec<SavedSignature>>().is_empty());
    assert!(app.post("/api/signatures/import", &"words").await.text().contains("not an image"));
}

#[tokio::test]
async fn fonts_can_be_listed_and_loaded() {
    let app = TestApp::start().await;
    let fonts: Vec<InstalledFont> = app.get("/api/fonts").await.json();
    assert!(fonts.iter().any(|font| font.name == "Helvetica-Bold" && font.title() == "Helvetica — Bold"));
    assert_eq!(app.get("/api/fonts/No-Such-Font").await.status, StatusCode::NOT_FOUND);
    let stand_in: InstalledFont = app.get("/api/fonts/NoSuchMono-Bold/stand-in").await.json();
    assert_eq!(stand_in.name, "Courier-Bold");
    if let Some(font) = fonts.iter().find(|font| font.family.starts_with("Noto")) {
        let file = app.get(&format!("/api/fonts/{}", font.name)).await;
        assert!(file.header(header::CONTENT_TYPE).starts_with("font/"));
        assert!(file.body.len() > 1_000);
    }
}
