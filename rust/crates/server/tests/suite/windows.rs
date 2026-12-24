use crate::support::TestApp;
use axum::http::StatusCode;
use model::{
    app::Capabilities,
    event::ServerEvent,
    file::FileOperation,
    recent::Recent,
    session::Session,
    settings::Settings,
    window::{ClosedWindow, Start, Wish},
    workspace::{Workspace, WorkspaceKind},
};
use serde_json::json;
use std::time::Duration;
use uuid::Uuid;

async fn wish(app: &TestApp, wish: Wish) -> Option<Start> {
    assert_eq!(app.post("/api/open", &[wish]).await.status, StatusCode::OK);
    app.desktop.opened.lock().unwrap().pop()
}

async fn open(app: &TestApp, paths: &[&str]) -> Start {
    wish(app, Wish::Files { paths: paths.iter().map(|path| app.absolute(path)).collect() }).await.unwrap()
}

/// What every open window has to do.
async fn show(app: &TestApp, window: Uuid, place: Option<Uuid>) {
    assert_eq!(app.put(&format!("/api/windows/{window}"), &place).await.status, StatusCode::OK);
}

async fn session(app: &TestApp, place: Uuid) -> Session {
    app.get(&format!("/api/workspaces/{place}/session")).await.json()
}

async fn last_closed(app: &TestApp) -> Option<ClosedWindow> {
    app.get("/api/windows/closed").await.json()
}

#[tokio::test]
async fn files_from_outside_get_a_window_of_their_own() {
    let app = TestApp::start().await;
    app.write("a/b.md", "");
    app.write("c.pdf", "");
    // They are in the documents folder, so the user may want to see that instead.
    let Start::Choose(solo) = open(&app, &["a/b.md", "c.pdf"]).await else { panic!("there is a choice") };
    let session = session(&app, solo).await;
    let paths: Vec<&str> = session.tabs.iter().map(|tab| tab.panes[0].path.as_str()).collect();
    assert_eq!(paths, [app.absolute("a/b.md"), app.absolute("c.pdf")]);
    let last = app.get("/api/capabilities").await.json::<Capabilities>().last_workspace;
    assert_eq!(last, None, "it is not where someone works");

    app.delete(&format!("/api/workspaces/{}", app.workspace.id), &()).await;
    assert!(matches!(open(&app, &["c.pdf"]).await, Start::Place(_)), "no workspace has it");
    assert_eq!(wish(&app, Wish::Window).await, Some(Start::Welcome));
}

#[tokio::test]
async fn nobody_is_asked_who_does_not_want_it() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    assert!(matches!(open(&app, &["a.md"]).await, Start::Choose(_)));
    app.put("/api/settings", &Settings { offer_workspaces: false, ..Default::default() }).await;
    assert!(matches!(open(&app, &["a.md"]).await, Start::Place(_)));
}

#[tokio::test]
async fn folders_from_outside_become_workspaces() {
    let app = TestApp::start().await;
    app.write("a/b.md", "");
    let folder = |temporary| Wish::Folder { path: app.absolute("a"), temporary };
    let Some(Start::Place(first)) = wish(&app, folder(false)).await else { panic!("a folder is a workspace") };
    assert_eq!(wish(&app, folder(false)).await, Some(Start::Place(first)), "and stays the same one");
    let known = app.get("/api/workspaces").await.json::<Vec<Workspace>>().pop().unwrap();
    assert_eq!((known.id, known.name.as_str(), known.kind), (first, "a", WorkspaceKind::Folder));

    // A window that shows it already is enough, unless another one is wanted.
    let window = Uuid::new_v4();
    show(&app, window, Some(first)).await;
    assert_eq!(wish(&app, folder(false)).await, None);
    assert_eq!(*app.desktop.focused.lock().unwrap(), [window]);
    assert_eq!(wish(&app, Wish::Place { id: first, new_window: true }).await, Some(Start::Place(first)));

    let Some(Start::Place(solo)) = wish(&app, folder(true)).await else { panic!("it has its own window") };
    let tree = app.get(&format!("/api/workspaces/{solo}/tree")).await.text();
    assert!(solo != first && tree.contains("b.md"));
}

#[tokio::test]
async fn groups_from_outside_come_into_the_window_in_front() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    app.write("b.md", "");
    let files = vec![app.absolute("a.md"), app.absolute("b.md")];
    let group = |workspace: Option<&str>, temporary| Wish::Group {
        files: files.clone(),
        workspace: workspace.map(str::to_owned),
        temporary,
    };
    let (front, solo) = (Uuid::new_v4(), Uuid::new_v4());
    let mut events = app.events(&format!("/api/events?window={front}")).await;
    show(&app, front, None).await;
    let Start::Choose(alone) = open(&app, &["a.md"]).await else { panic!() };
    show(&app, solo, Some(alone)).await;
    while !matches!(events.next().await, ServerEvent::WorkspacesChanged) {}

    assert_eq!(wish(&app, group(Some("DOCU ments"), false)).await, None);
    let made = app.get("/api/workspaces").await.json::<Vec<Workspace>>().pop().unwrap();
    assert_eq!((made.name.as_str(), made.parent), ("a +1", Some(app.workspace.id)));
    assert_eq!(events.next().await, ServerEvent::WorkspacesChanged);
    assert_eq!(events.next().await, ServerEvent::Show { window: front, place: made.id }, "Solo windows stay");
    assert_eq!(session(&app, made.id).await.tabs.len(), 2);

    let Some(Start::Place(copy)) = wish(&app, group(None, true)).await else { panic!("it has its own window") };
    let tree = app.get(&format!("/api/workspaces/{copy}/tree")).await.text();
    assert!(tree.contains("a.md") && tree.contains("b.md"));

    assert_eq!(wish(&app, group(Some("Nowhere"), false)).await, None);
    while !matches!(events.next().await, ServerEvent::Problem { .. }) {}
}

#[tokio::test(start_paused = true)]
async fn a_closed_window_can_come_back() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    let solo: Workspace = app.post("/api/solo", &json!({ "files": [app.absolute("a.md")] })).await.json();
    let window = Uuid::new_v4();
    let events = app.events(&format!("/api/events?window={window}")).await;
    show(&app, window, Some(solo.id)).await;
    assert_eq!(last_closed(&app).await, None);

    drop(events);
    tokio::time::sleep(Duration::from_secs(5)).await;
    let events = app.events(&format!("/api/events?window={window}")).await;
    tokio::time::sleep(Duration::from_secs(60)).await;
    assert_eq!(last_closed(&app).await, None, "it only lost its connection for a moment");

    drop(events);
    tokio::time::sleep(Duration::from_secs(60)).await;
    let closed = last_closed(&app).await.unwrap();
    assert_eq!((closed.place, closed.title.as_str()), (solo.id, "Solo"));
    show(&app, Uuid::new_v4(), Some(solo.id)).await;
    assert_eq!(last_closed(&app).await, None, "it is open again");
}

#[tokio::test]
async fn a_solo_window_that_becomes_a_workspace_leaves_nothing_behind() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    let solo: Workspace = app.post("/api/solo", &json!({ "files": [app.absolute("a.md")] })).await.json();
    let window = Uuid::new_v4();
    show(&app, window, Some(solo.id)).await;
    show(&app, window, Some(app.workspace.id)).await;
    assert_eq!(app.get("/api/workspaces").await.json::<Vec<Workspace>>().len(), 1);
}

#[tokio::test]
async fn windows_share_their_settings() {
    let app = TestApp::start().await;
    let mut events = app.events("/api/events").await;
    let window = Uuid::new_v4();
    app.put(&format!("/api/settings?window={window}"), &Settings::default()).await;
    assert_eq!(events.next().await, ServerEvent::SettingsChanged { window });
}

#[tokio::test]
async fn recent_files_are_remembered_until_they_are_gone() {
    let app = TestApp::start().await;
    for name in ["a.md", "b.pdf"] {
        app.write(name, "");
        let recent = json!({ "path": app.absolute(name), "kind": "pdf", "title": name });
        assert_eq!(app.put("/api/recents", &recent).await.status, StatusCode::OK);
    }
    let known = async || app.get("/api/recents").await.json::<Vec<Recent>>().into_iter().map(|recent| recent.title);
    assert!(known().await.eq(["b.pdf", "a.md"]));
    std::fs::remove_file(app.documents.join("b.pdf")).unwrap();
    assert!(known().await.eq(["a.md"]));
    app.delete(&format!("/api/recents?path={}", app.absolute("a.md")), &()).await;
    assert_eq!(known().await.count(), 0);
    let secret = json!({ "path": "/etc/passwd", "kind": "text", "title": "x" });
    assert_eq!(app.put("/api/recents", &secret).await.status, StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn a_new_pdf_is_asked_for_in_the_window_of_its_folder() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    let new = |folder: &str| Wish::NewPdf { folder: folder.to_owned(), name: "Sketch".into() };
    let folder = app.workspace.root.clone();
    assert_eq!(wish(&app, new(&folder)).await, Some(Start::Welcome), "nobody else could ask");
    let window = Uuid::new_v4();
    let mut events = app.events(&format!("/api/events?window={window}")).await;
    let asked = |window| ServerEvent::NewPdf { window, folder: folder.clone(), name: "Sketch".into() };
    assert_eq!(events.next().await, asked(None));

    show(&app, window, Some(app.workspace.id)).await;
    show(&app, Uuid::new_v4(), None).await;
    assert_eq!(wish(&app, new(&folder)).await, None);
    assert_eq!(events.next().await, asked(Some(window)));
    assert_eq!(*app.desktop.focused.lock().unwrap(), [window]);
}

#[tokio::test]
async fn documents_can_be_made_in_any_folder_the_server_may_use() {
    let app = TestApp::start().await;
    app.write("a/b.md", "");
    let note = |parent: String| FileOperation::CreateNote { parent, name: "Idea".into() };
    let made = app.post("/api/documents", &note(app.absolute("a"))).await;
    assert_eq!(made.json::<String>(), app.absolute("a/Idea.md"));
    assert_eq!(app.post("/api/documents", &note("/etc".into())).await.status, StatusCode::FORBIDDEN);
    let wrong = FileOperation::Trash { path: app.absolute("a/b.md") };
    assert!(app.post("/api/documents", &wrong).await.status.is_client_error());
}

#[tokio::test]
async fn a_window_closes_when_its_page_says_so() {
    let app = TestApp::start().await;
    let window = Uuid::new_v4();
    app.put(&format!("/api/windows/{window}/closing"), &false).await;
    assert_eq!(*app.desktop.kept.lock().unwrap(), [window]);
    app.put(&format!("/api/windows/{window}/closing"), &true).await;
    assert_eq!(*app.desktop.closed.lock().unwrap(), [window]);
    app.post(&format!("/api/reveal?path={}", app.absolute("a.md")), &()).await;
    assert_eq!(*app.desktop.revealed.lock().unwrap(), [app.documents.join("a.md")]);
}
