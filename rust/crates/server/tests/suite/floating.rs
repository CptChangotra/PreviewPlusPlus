//! Picture in Picture.

use crate::support::TestApp;
use axum::http::{StatusCode, header};
use model::{
    document::DocumentKind,
    event::ServerEvent,
    file::FileOperation,
    floating::{Floating, Followed},
    session::ViewState,
};
use uuid::Uuid;

async fn float(app: &TestApp, owner: Uuid, path: &str) -> Floating {
    let kind = DocumentKind::detect(path).unwrap();
    let floating = Floating::new(owner, app.workspace.id, path, kind, &ViewState::default());
    assert_eq!(app.post("/api/floating", &floating).await.status, StatusCode::OK);
    floating
}

#[tokio::test]
async fn a_document_floats_until_it_is_closed_or_goes_back_to_its_tab() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    let owner = Uuid::new_v4();
    let mut events = app.events("/api/events").await;
    let first = float(&app, owner, "a.md").await;
    assert_eq!(events.next().await, ServerEvent::FloatingChanged { all: vec![first.clone()] });
    let address = format!("/api/floating/{}", first.id);
    assert_eq!(app.get(&address).await.json::<Floating>(), first);

    let second = float(&app, owner, "a.md").await;
    float(&app, Uuid::new_v4(), "a.md").await;
    let steps: Vec<usize> = app.desktop.floating.lock().unwrap().iter().map(|(_, others)| *others).collect();
    assert_eq!(steps, [0, 1, 0], "windows of one owner must not hide each other");

    // It keeps the file, wherever that goes.
    let rename = FileOperation::Rename { path: "a.md".into(), name: "b.md".into() };
    assert_eq!(app.post(&app.at("files"), &rename).await.status, StatusCode::OK);
    assert_eq!(app.get(&address).await.json::<Floating>().pane.path, "b.md");

    let followed = Followed::Return("b.md".into());
    assert_eq!(app.post(&format!("{address}/follow"), &followed).await.status, StatusCode::OK);
    assert_eq!(*app.desktop.focused.lock().unwrap(), [owner]);
    assert_eq!(*app.desktop.closed.lock().unwrap(), [first.id]);
    let place = app.workspace.id;
    let expected = ServerEvent::Follow { window: owner, place, followed: followed.clone() };
    while events.next().await != expected {}

    let status = app.post(&format!("{address}/follow"), &followed).await.status;
    assert_eq!(status, StatusCode::NOT_FOUND, "it is gone");
    app.delete(&format!("/api/floating/{}", second.id), &()).await;
    assert_eq!(app.get(&format!("/api/floating/{}", second.id)).await.status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn a_new_window_knows_what_floats() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    let floating = float(&app, Uuid::new_v4(), "a.md").await;
    let event = app.events("/api/events").await.next().await;
    assert_eq!(event, ServerEvent::FloatingChanged { all: vec![floating] });
}

/// A browser shows the page inside of a window that belongs to the app's own page.
#[tokio::test]
async fn only_floating_pages_may_be_part_of_another() {
    let app = TestApp::start().await;
    let policy = async |address: String| app.get(&address).await.header(header::CONTENT_SECURITY_POLICY).to_owned();
    let (page, floating) = (policy("/".into()).await, policy(format!("/?floating={}", Uuid::nil())).await);
    if !page.is_empty() {
        assert!(page.contains("frame-ancestors 'none'") && floating.contains("frame-ancestors 'self'"));
    }
}
