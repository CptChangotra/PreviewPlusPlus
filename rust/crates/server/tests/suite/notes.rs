use crate::support::TestApp;
use axum::http::StatusCode;
use model::{
    document::FileVersion,
    file::{SaveText, TextFile},
    link::{Graph, Mention},
    markdown::{RenderRequest, RenderedNote},
};

#[tokio::test]
async fn saving_never_overwrites_someone_elses_change() {
    let app = TestApp::start().await;
    app.write("a.md", "first");
    let file: TextFile = app.get(&app.at("text?path=a.md")).await.json();
    let save = SaveText { text: "second".into(), base: file.version };
    let version: FileVersion = app.put(&app.at("text?path=a.md"), &save).await.json();

    app.write("a.md", "changed in vim");
    let stale = SaveText { text: "third".into(), base: version };
    assert_eq!(app.put(&app.at("text?path=a.md"), &stale).await.status, StatusCode::CONFLICT);
    assert_eq!(app.read("a.md"), "changed in vim");
}

#[tokio::test]
async fn links_lead_somewhere_and_back() {
    let app = TestApp::start().await;
    app.write("Vectors.md", "# Vectors");
    app.write("deep/Matrices.md", "See [[Vectors]].");
    let mentions: Vec<Mention> = app.get(&app.at("backlinks?path=Vectors.md")).await.json();
    assert_eq!((mentions[0].path.as_str(), mentions[0].line), ("deep/Matrices.md", 0));
    let graph: Graph = app.get(&app.at("graph")).await.json();
    assert_eq!((graph.nodes.len(), graph.edges.len()), (2, 1));

    let request = RenderRequest { path: "deep/Matrices.md".into(), text: "[[Vectors]] [[Nowhere]]".into() };
    let note: RenderedNote = app.post(&app.at("render"), &request).await.json();
    assert!(note.html.contains("data-path=\"Vectors.md\"") && note.html.contains("class=\"missing\""), "{}", note.html);
}
