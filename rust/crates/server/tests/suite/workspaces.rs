use crate::support::TestApp;
use axum::http::StatusCode;
use model::{
    app::Capabilities,
    document::DocumentKind,
    session::{Pane, Session, SidebarPanel, Tab},
    settings::Settings,
    workspace::{FolderListing, Workspace, WorkspaceColor},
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
async fn only_documents_can_be_opened() {
    let app = TestApp::start().await;
    app.write("a.exe", "");
    let open = async |file: &str| app.post("/api/solo", &json!({ "files": [file] })).await.status;
    assert_eq!(open(&app.absolute("a.exe")).await, StatusCode::UNPROCESSABLE_ENTITY);
    assert_eq!(open("/etc/passwd").await, StatusCode::FORBIDDEN);
    assert_eq!(app.post("/api/solo", &json!({ "root": "/etc" })).await.status, StatusCode::FORBIDDEN);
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

#[tokio::test]
async fn new_workspaces_start_as_the_settings_say() {
    let app = TestApp::start().await;
    let mut settings = Settings::default();
    settings.views.show_right = true;
    settings.views.space = SidebarPanel::Tabs;
    app.put("/api/settings", &settings).await;
    let session: Session = app.get(&app.at("session")).await.json();
    assert_eq!((session.sidebar.right_open, session.sidebar.panel), (true, SidebarPanel::Tabs));
}

#[tokio::test]
async fn a_workspace_can_get_another_folder_and_place() {
    let app = TestApp::start().await;
    for name in ["Math", "Physics"] {
        std::fs::create_dir(app.documents.join(name)).unwrap();
    }
    app.write("Physics/ice.md", "");
    let math: Workspace = app.post("/api/workspaces", &json!({ "root": app.documents.join("Math") })).await.json();
    let address = format!("/api/workspaces/{}", math.id);
    app.get(&format!("{address}/tree")).await;

    let moved = app.patch(&address, &json!({ "root": app.documents.join("Physics"), "move_by": -1 })).await;
    assert!(moved.json::<Workspace>().root.ends_with("Physics"));
    assert!(app.get(&format!("{address}/tree")).await.text().contains("ice.md"), "the new folder is shown");
    assert_eq!(app.get("/api/workspaces").await.json::<Vec<Workspace>>()[0].id, math.id);

    assert_eq!(app.patch(&address, &json!({ "root": "/etc" })).await.status, StatusCode::FORBIDDEN);
    let taken = app.patch(&address, &json!({ "root": app.documents })).await;
    assert_ne!(taken.status, StatusCode::OK, "one folder belongs to one workspace");
}

#[tokio::test]
async fn the_practice_workspace_keeps_what_was_written_in_it() {
    let app = TestApp::start().await;
    assert!(app.get("/api/settings").await.json::<Settings>().tour_pending, "new users are offered the tour");
    let practice: Workspace = app.post("/api/practice", &()).await.json();
    assert_eq!((practice.name.as_str(), practice.color), ("Practice", WorkspaceColor::Ocean));
    let tree = app.get(&format!("/api/workspaces/{}/tree", practice.id)).await.text();
    for name in ["Lecture - How Memory Works.pdf", "My Notes.md", "Study Tips.md"] {
        assert!(tree.contains(name), "{name}: {tree}");
    }
    app.write("Practice/My Notes.md", "mine");
    let again: Workspace = app.post("/api/practice", &()).await.json();
    assert_eq!(again.id, practice.id);
    assert_eq!(app.read("Practice/My Notes.md"), "mine");
}
