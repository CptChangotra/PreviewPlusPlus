use crate::support::TestApp;
use axum::http::StatusCode;
use model::{
    app::Capabilities,
    document::DocumentKind,
    event::ServerEvent,
    session::{Pane, Session, Tab},
    workspace::{FolderListing, Workspace, WorkspaceKind},
};
use serde_json::json;

#[tokio::test]
async fn a_fresh_container_shows_its_documents() {
    let app = TestApp::start().await;
    assert_eq!(app.workspace.name, "Documents");
    assert_eq!(app.workspace.root, app.documents.to_str().unwrap());
}

#[tokio::test]
async fn workspaces_stay_inside_the_documents_volume() {
    let app = TestApp::start().await;
    std::fs::create_dir(app.documents.join("Math")).unwrap();
    for root in ["/etc", "/", app.documents.join("..").to_str().unwrap()] {
        assert_eq!(app.post("/api/workspaces", &json!({ "root": root })).await.status, StatusCode::FORBIDDEN, "{root}");
        assert_eq!(app.get(&format!("/api/folders?path={root}")).await.status, StatusCode::FORBIDDEN, "{root}");
    }
    let listing: FolderListing = app.get("/api/folders").await.json();
    assert_eq!((listing.folders, listing.parent), (vec!["Math".to_owned()], None));

    let root = app.documents.join("Math");
    let created: Workspace = app.post("/api/workspaces", &json!({ "root": root })).await.json();
    let again: Workspace = app.post("/api/workspaces", &json!({ "root": root })).await.json();
    assert_eq!((created.name.as_str(), created.id), ("Math", again.id));
}

#[tokio::test]
async fn open_tabs_come_back() {
    let app = TestApp::start().await;
    let tab = Tab::new(Pane::new("a.md", DocumentKind::Markdown));
    let session = Session { active_tab: Some(tab.id), tabs: vec![tab], ..Default::default() };
    app.put(&app.at("session"), &session).await;
    assert_eq!(app.get(&app.at("session")).await.json::<Session>(), session);
}

#[tokio::test]
async fn documents_opened_before_the_window_wait_for_it() {
    let app = TestApp::start().await;
    app.write("a/b.md", "");
    let paths = [app.documents.join("a/b.md"), app.documents.join("a")];
    assert_eq!(app.post("/api/open", &json!({ "paths": paths })).await.status, StatusCode::OK);
    let folder = app.get("/api/workspaces").await.json::<Vec<Workspace>>().pop().unwrap();
    assert_eq!((folder.name.as_str(), folder.kind), ("a", WorkspaceKind::Folder), "opening a folder adds it");

    let mut events = app.events("/api/events").await;
    assert_eq!(events.next().await, ServerEvent::OpenDocument { workspace: app.workspace.id, path: "a/b.md".into() });
    assert_eq!(events.next().await, ServerEvent::OpenDocument { workspace: folder.id, path: String::new() });
}

#[tokio::test]
async fn only_documents_can_be_opened() {
    let app = TestApp::start().await;
    app.write("a.exe", "");
    let open = async |path: std::path::PathBuf| app.post("/api/open", &json!({ "paths": [path] })).await.status;
    assert_eq!(open(app.documents.join("a.exe")).await, StatusCode::UNPROCESSABLE_ENTITY);
    assert_eq!(open("/etc".into()).await, StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn the_last_workspace_is_remembered() {
    let app = TestApp::start().await;
    let last = async || app.get("/api/capabilities").await.json::<Capabilities>().last_workspace;
    assert_eq!(last().await, None);
    std::fs::create_dir(app.documents.join("Math")).unwrap();
    let math: Workspace = app.post("/api/workspaces", &json!({ "root": app.documents.join("Math") })).await.json();
    app.get(&format!("/api/workspaces/{}/session", math.id)).await;
    assert_eq!(last().await, Some(math.id));
    app.get(&app.at("session")).await;
    assert_eq!(last().await, Some(app.workspace.id));
}
