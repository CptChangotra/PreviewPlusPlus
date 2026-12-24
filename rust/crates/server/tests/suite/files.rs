use crate::support::{TestApp, request};
use axum::{
    body::Body,
    http::{Method, StatusCode, header},
};
use model::{
    document::{DocumentKind, StatusTag},
    file::{FileEntry, FileNode, FileOperationResult, OtherApp, Pasted},
    quick_open::FoundFile,
    search::{FindOptions, Place, Scan, SearchRequest, SearchResults, SearchStage},
};
use serde_json::json;

#[tokio::test]
async fn files_can_be_organised() {
    let app = TestApp::start().await;
    let operate = async |operation| app.post(&app.at("files"), &operation).await.json::<FileOperationResult>().path;
    assert_eq!(operate(json!({ "op": "create_note", "parent": "", "name": "Idea" })).await.as_deref(), Some("Idea.md"));
    assert_eq!(operate(json!({ "op": "create_folder", "parent": "", "name": "W1" })).await.as_deref(), Some("W1"));
    let tagged = app.put(&app.at("tag?path=Idea.md"), &Some(StatusTag::Done)).await;
    assert_eq!(tagged.json::<String>(), "Idea #done.md", "the name shows it as well");
    assert_eq!(
        operate(json!({ "op": "rename", "path": "Idea #done.md", "name": "Plan" })).await.as_deref(),
        Some("Plan #done.md")
    );
    assert_eq!(
        operate(json!({ "op": "move", "path": "Plan #done.md", "folder": "W1" })).await.as_deref(),
        Some("W1/Plan #done.md")
    );

    let tree: Vec<FileNode> = app.get(&app.at("tree")).await.json();
    let file = tree[0].files()[0].clone();
    assert!(matches!(file.entry, FileEntry::File { tag: Some(StatusTag::Done), .. }), "tags follow their file");

    let untagged = app.put(&app.at("tag?path=W1/Plan%20%23done.md"), &None::<StatusTag>).await;
    assert_eq!(untagged.json::<String>(), "W1/Plan.md");
}

#[tokio::test]
async fn deleting_can_be_undone() {
    let app = TestApp::start().await;
    app.write("W1/Idea.md", "precious");
    let trash: FileOperationResult = app.post(&app.at("files"), &json!({ "op": "trash", "path": "W1" })).await.json();
    assert!(!app.documents.join("W1").exists());
    assert_eq!(std::fs::read_dir(app.documents.join(".trash")).unwrap().count(), 1);

    let restore = json!({ "op": "restore", "trashed": trash.trashed });
    let restored: FileOperationResult = app.post(&app.at("files"), &restore).await.json();
    assert_eq!((restored.path.as_deref(), app.read("W1/Idea.md").as_str()), (Some("W1"), "precious"));
    assert_eq!(app.post(&app.at("files"), &restore).await.status, StatusCode::NOT_FOUND, "only once");
}

#[tokio::test]
async fn files_are_copied_and_pasted() {
    let app = TestApp::start().await;
    app.write("a.md", "one");
    app.write("W1/b.md", "two");
    assert!(!app.get("/api/copied").await.json::<bool>());
    app.post(&app.at("copied"), &["a.md", "W1"]).await;
    assert!(app.get("/api/copied").await.json::<bool>());
    let pasted: Pasted = app.post(&app.at("paste?path=W1"), &()).await.json();
    assert_eq!(
        (pasted.paths, pasted.failures.len()),
        (vec!["W1/a.md".to_owned()], 1),
        "a folder is not put into itself"
    );
    let pasted: Pasted = app.post(&app.at("paste?path="), &()).await.json();
    assert_eq!(pasted.paths, ["a copy.md", "W1 copy"]);
    assert!(app.post(&app.at("copied"), &["../x"]).await.status.is_client_error());
}

#[tokio::test]
async fn files_are_found_wherever_they_are() {
    let app = TestApp::start().await;
    app.write("deep/down/Thesis.pdf", "");
    let found: Vec<FoundFile> = app.get("/api/computer?query=thes").await.json();
    assert_eq!(found[0].path, app.absolute("deep/down/Thesis.pdf"));
}

#[tokio::test]
async fn other_apps_can_have_a_file() {
    let app = TestApp::start().await;
    app.write("a.md", "");
    let apps: Vec<OtherApp> = app.get(&app.at("apps?path=a.md")).await.json();
    app.post(&app.at(&format!("open-with?path=a.md&app={}", apps[0].id)), &()).await;
    app.post(&app.at("open-terminal?path="), &()).await;
    app.post(&app.at("info"), &["a.md"]).await;
    let expected = [(app.documents.join("a.md"), apps[0].id.clone()), (app.documents.clone(), "terminal".into())];
    assert_eq!(*app.desktop.opened_with.lock().unwrap(), expected);
    assert_eq!(*app.desktop.revealed.lock().unwrap(), [app.documents.join("a.md")]);
}

#[tokio::test]
async fn the_name_decides_what_a_new_file_becomes() {
    let app = TestApp::start().await;
    app.write("b/keep.md", "");
    let create = async |name: &str| {
        app.post(&app.at("files"), &json!({ "op": "create_file", "parent": "b", "name": name })).await
    };
    let path = async |name| create(name).await.json::<FileOperationResult>().path;
    assert_eq!(path("Plan").await.as_deref(), Some("b/Plan.md"));
    assert_eq!(path("list.txt").await.as_deref(), Some("b/list.txt"));
    assert_eq!(path("Sheet.pdf").await.as_deref(), Some("b/Sheet.pdf"));
    assert!(std::fs::read(app.documents.join("b/Sheet.pdf")).unwrap().starts_with(b"%PDF"));
    assert!(create("../out").await.status.is_client_error());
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
    let found = app.find("eigenvalues", SearchStage::Texts(DocumentKind::Markdown)).await;
    let hit = &found.hits[0];
    assert_eq!((hit.path.as_str(), hit.place, hit.range.clone()), ("n/a.md", Some(Place::Line(1)), 8..19));
    assert_eq!(&hit.snippet[hit.highlight.clone()], "Eigenvalues");
    assert_eq!(app.find("eigenvalues", SearchStage::Texts(DocumentKind::Pdf)).await, SearchResults::default());
}

#[tokio::test]
async fn search_finds_names_in_the_order_people_expect() {
    let app = TestApp::start().await;
    for name in ["Sheet 10.md", "b/Sheet 2.txt", "Other.md"] {
        app.write(name, "");
    }
    let found = app.find("sheet", SearchStage::Names).await;
    let paths: Vec<_> = found.hits.iter().map(|hit| hit.path.as_str()).collect();
    assert_eq!(paths, ["b/Sheet 2.txt", "Sheet 10.md"]);
    assert!(found.hits.iter().all(|hit| hit.is_name && hit.place.is_none()));
}

#[tokio::test]
async fn pages_without_text_have_to_be_recognised_first() {
    let app = TestApp::start().await;
    let create = json!({ "op": "create_pdf", "parent": "", "name": "Empty" });
    app.post(&app.at("files"), &create).await.json::<FileOperationResult>();
    let found = app.find("word", SearchStage::Texts(DocumentKind::Pdf)).await;
    assert_eq!((found.hits.len(), found.scans), (0, vec![Scan { path: "Empty.pdf".into(), page: 0 }]));
}

#[tokio::test]
async fn a_wrong_expression_is_told() {
    let app = TestApp::start().await;
    let options = FindOptions { regex: true, ..FindOptions::default() };
    let request = SearchRequest { query: "(".into(), options, kind: None, stage: SearchStage::Names };
    let answer = app.post(&app.at("search"), &request).await;
    assert_eq!(answer.status, StatusCode::BAD_REQUEST);
}
