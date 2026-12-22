use crate::support::{TestApp, request};
use axum::{
    body::Body,
    http::{Method, StatusCode, header},
};
use model::{
    document::StatusTag,
    file::{FileEntry, FileNode, FileOperationResult},
    search::{Place, SearchResults},
};
use serde_json::json;

#[tokio::test]
async fn files_can_be_organised() {
    let app = TestApp::start().await;
    let operate = async |operation| app.post(&app.at("files"), &operation).await.json::<FileOperationResult>().path;
    assert_eq!(operate(json!({ "op": "create_note", "parent": "", "name": "Idea" })).await.as_deref(), Some("Idea.md"));
    assert_eq!(operate(json!({ "op": "create_folder", "parent": "", "name": "W1" })).await.as_deref(), Some("W1"));
    app.put(&app.at("tag?path=Idea.md"), &Some(StatusTag::Done)).await;
    assert_eq!(
        operate(json!({ "op": "move", "path": "Idea.md", "folder": "W1" })).await.as_deref(),
        Some("W1/Idea.md")
    );

    let tree: Vec<FileNode> = app.get(&app.at("tree")).await.json();
    let file = tree[0].files()[0].clone();
    assert!(matches!(file.entry, FileEntry::File { tag: Some(StatusTag::Done), .. }), "tags follow their file");

    assert_eq!(operate(json!({ "op": "trash", "path": "W1/Idea.md" })).await, None);
    assert!(!app.documents.join("W1/Idea.md").exists());
    assert_eq!(std::fs::read_dir(app.documents.join(".trash")).unwrap().count(), 1);
}

#[tokio::test]
async fn uploads_never_overwrite() {
    let app = TestApp::start().await;
    app.write("a.txt", "mine");
    let upload = request(Method::POST, &app.at("upload?folder=&name=a.txt")).body(Body::from("theirs")).unwrap();
    assert_eq!(app.send(upload).await.json::<FileOperationResult>().path.as_deref(), Some("a 2.txt"));
    assert_eq!((app.read("a.txt"), app.read("a 2.txt")), ("mine".into(), "theirs".into()));
}

#[tokio::test]
async fn uploads_the_app_cannot_show_are_refused() {
    let app = TestApp::start().await;
    let upload = request(Method::POST, &app.at("upload?folder=&name=a.exe")).body(Body::from("x")).unwrap();
    assert_eq!(app.send(upload).await.status, StatusCode::UNPROCESSABLE_ENTITY);
    assert!(!app.documents.join("a.exe").exists());
}

#[tokio::test]
async fn nothing_outside_the_workspace_is_reachable() {
    let app = TestApp::start().await;
    for route in ["raw", "text", "pdf/info", "book/info"] {
        for path in ["../data/previewplusplus.sqlite", "/etc/passwd", "a/../../x"] {
            assert_eq!(
                app.get(&app.at(&format!("{route}?path={path}"))).await.status,
                StatusCode::FORBIDDEN,
                "{route} {path}"
            );
        }
    }
    let sneaky = request(Method::POST, &app.at("upload?folder=&name=..%2Fx.md")).body(Body::from("x")).unwrap();
    assert_eq!(app.send(sneaky).await.status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn served_files_cannot_act_as_part_of_the_app() {
    let app = TestApp::start().await;
    app.write("x.svg", "<svg xmlns='http://www.w3.org/2000/svg'><script>alert(1)</script></svg>");
    let answer = app.get(&app.at("raw?path=x.svg")).await;
    assert_eq!(answer.header(header::CONTENT_TYPE), "image/svg+xml");
    assert!(answer.header(header::CONTENT_SECURITY_POLICY).contains("sandbox"));
    assert_eq!(answer.header(header::X_CONTENT_TYPE_OPTIONS), "nosniff");
}

#[tokio::test]
async fn search_looks_inside_files() {
    let app = TestApp::start().await;
    app.write("n/a.md", "one\nTwo Eigenvalues\n");
    let found: SearchResults = app.get(&app.at("search?query=eigenvalues")).await.json();
    assert_eq!((found.hits[0].path.as_str(), found.hits[0].place), ("n/a.md", Place::Line(1)));
}
