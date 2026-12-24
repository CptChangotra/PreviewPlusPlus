use crate::support::TestApp;
use axum::http::StatusCode;
use model::{
    document::FileVersion,
    file::{SaveText, TextFile},
    link::{Graph, GraphPlaces, Mention},
    markdown::{RenderRequest, RenderedNote},
    search::{FindOptions, FindRequest},
};

#[tokio::test]
async fn saving_never_overwrites_someone_elses_change() {
    let app = TestApp::start().await;
    app.write("a.md", "first");
    let file: TextFile = app.get(&app.at("text?path=a.md")).await.json();
    let save = SaveText { text: "second".into(), base: Some(file.version) };
    let version: FileVersion = app.put(&app.at("text?path=a.md"), &save).await.json();

    app.write("a.md", "changed in vim");
    let stale = SaveText { text: "third".into(), base: Some(version) };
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

#[tokio::test]
async fn the_graph_looks_the_same_the_next_time() {
    let app = TestApp::start().await;
    app.write("Vectors.md", "[[Matrices]]");
    let graph: Graph = app.get(&app.at("graph")).await.json();
    assert_eq!(graph.missing.len(), 1);

    let empty: GraphPlaces = app.get(&app.at("graph/places")).await.json();
    assert!(empty.is_empty());
    let places = GraphPlaces::from([("Vectors.md".to_owned(), (12.5, -40.0))]);
    assert!(app.put(&app.at("graph/places"), &places).await.status.is_success());
    let kept: GraphPlaces = app.get(&app.at("graph/places")).await.json();
    assert_eq!(kept, places);
}

#[tokio::test]
async fn words_are_found_in_text_that_is_not_saved_yet() {
    let app = TestApp::start().await;
    let find = async |query: &str, options| {
        let request = FindRequest { text: "Été one, two\nOne".into(), query: query.into(), options };
        app.post(&app.at("find"), &request).await
    };
    let found: Vec<std::ops::Range<usize>> = find("one", FindOptions::default()).await.json();
    assert_eq!(found, [6..9, 15..18]);
    let pattern = FindOptions { regex: true, ..Default::default() };
    assert_eq!(find("(", pattern).await.status, StatusCode::BAD_REQUEST);
}
