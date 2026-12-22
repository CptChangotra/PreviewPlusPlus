use crate::support::TestApp;
use axum::http::{StatusCode, header};
use model::{
    document::FileVersion,
    file::FileOperationResult,
    pdf::{
        Annotation, AnnotationShape, InkColor, PageStyle, PdfEdit, PdfEditRequest, PdfInfo, Rect, RedactionMark,
        RedactionRequest,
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
    let shape = AnnotationShape::TextBox { rect, text: "Remember this".into(), font_size: 14.0 };
    PdfEditRequest { base: base.clone(), edit: PdfEdit::AddAnnotation { page: 0, color: InkColor::Blue, shape } }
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
    let request = RedactionRequest { base: edited.version, marks: vec![RedactionMark { page: 0, rect }] };
    let copy: FileOperationResult = app.post(&app.at("pdf/redact?path=a.pdf"), &request).await.json();
    assert_eq!(copy.path.as_deref(), Some("a (redacted).pdf"));
    let left: Vec<Annotation> = app.get(&app.at("pdf/annotations?path=a%20(redacted).pdf")).await.json();
    let original: Vec<Annotation> = app.get(&app.at("pdf/annotations?path=a.pdf")).await.json();
    assert_eq!((left.len(), original.len()), (0, 1));
}
