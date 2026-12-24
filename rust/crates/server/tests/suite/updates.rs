use crate::support::TestApp;
use axum::http::StatusCode;
use model::{
    event::ServerEvent,
    update::{AppUpdate, UpdateStep},
};
use serde_json::json;

#[tokio::test]
async fn windows_hear_about_a_new_version_whenever_they_open() {
    let app = TestApp::start().await;
    let mut early = app.events("/api/events").await;
    let found: Option<AppUpdate> = app.post("/api/update/check", &()).await.json();
    let found = found.unwrap();
    assert_eq!((found.version.as_str(), found.running.as_str()), ("99.0.0", env!("CARGO_PKG_VERSION")));
    let expected = ServerEvent::UpdateChanged { update: Some(found) };
    assert_eq!(early.next().await, expected);
    assert_eq!(app.events("/api/events").await.next().await, expected, "a window that opens later");

    app.post("/api/update/put-off", &()).await;
    assert_eq!(early.next().await, ServerEvent::UpdateChanged { update: None });
}

#[tokio::test]
async fn a_server_is_updated_by_hand_and_never_restarts() {
    let app = TestApp::start().await;
    let found: Option<AppUpdate> = app.post("/api/update/check", &()).await.json();
    assert!(matches!(found.unwrap().step, UpdateStep::ByHand { .. }));
    for step in ["download", "install", "retry", "stop"] {
        assert_eq!(app.post(&format!("/api/update/{step}"), &()).await.status, StatusCode::OK, "{step}");
    }
    let restart = app.post("/api/update/restart", &json!({ "open": null })).await;
    assert_eq!(restart.status, StatusCode::BAD_REQUEST);
}
