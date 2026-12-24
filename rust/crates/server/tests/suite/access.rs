use crate::support::{TestApp, request};
use axum::{
    body::Body,
    http::{Method, Request, StatusCode, header},
};
use serde_json::json;
use server::Access;

fn password() -> TestApp {
    TestApp::with(Access::Password("correct horse".into()))
}

#[tokio::test]
async fn without_a_password_only_local_names_work() {
    let app = TestApp::with(Access::Localhost);
    assert_eq!(app.get("/api/workspaces").await.status, StatusCode::OK);
    let foreign = Request::get("/api/workspaces").header(header::HOST, "rebound.example").body(Body::empty()).unwrap();
    assert_eq!(app.send(foreign).await.status, StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn other_websites_cannot_change_anything() {
    let app = TestApp::with(Access::Localhost);
    let from = |origin: &str| {
        let request = request(Method::POST, "/api/workspaces").header(header::ORIGIN, origin);
        request.header(header::CONTENT_TYPE, "application/json").body(Body::from("{}")).unwrap()
    };
    assert_eq!(app.send(from("https://evil.example")).await.status, StatusCode::FORBIDDEN);
    assert_ne!(app.send(from("http://localhost:8080")).await.status, StatusCode::FORBIDDEN);
}

#[tokio::test]
async fn a_password_protects_every_document_route() {
    let app = password();
    for address in ["/api/workspaces", "/api/settings", "/api/events", &app.at("raw?path=a.md"), "/api/nonsense"] {
        assert_eq!(app.get(address).await.status, StatusCode::UNAUTHORIZED, "{address}");
    }
    assert_eq!(app.post("/api/login", &json!({ "password": "wrong" })).await.status, StatusCode::UNAUTHORIZED);

    let signed_in = app.post("/api/login", &json!({ "password": "correct horse" })).await;
    let cookie = signed_in.header(header::SET_COOKIE);
    assert!(cookie.contains("HttpOnly") && cookie.contains("SameSite=Strict") && !cookie.contains("correct"));
    let cookie = cookie.split(';').next().unwrap();
    let with_cookie = |cookie: &str| {
        request(Method::GET, "/api/workspaces").header(header::COOKIE, cookie).body(Body::empty()).unwrap()
    };
    assert_eq!(app.send(with_cookie(cookie)).await.status, StatusCode::OK);
    assert_eq!(app.send(with_cookie("previewplusplus_session=guess")).await.status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn the_desktop_window_trades_its_token_for_a_cookie() {
    let app = TestApp::with(Access::Token("secret".into()));
    assert_eq!(app.get("/?token=wrong").await.status, StatusCode::UNAUTHORIZED);
    let answer = app.get("/?token=secret").await;
    assert_eq!((answer.status, answer.header(header::LOCATION)), (StatusCode::SEE_OTHER, "/"));
    assert!(!answer.header(header::SET_COOKIE).contains("secret"));
    assert_eq!(app.get("/api/workspaces").await.status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn a_second_desktop_process_shows_the_token_itself() {
    let app = TestApp::with(Access::Token("secret".into()));
    let ask = async |token: &str| {
        let request = request(Method::GET, "/api/workspaces").header(header::AUTHORIZATION, format!("Bearer {token}"));
        app.send(request.body(Body::empty()).unwrap()).await.status
    };
    assert_eq!(ask("secret").await, StatusCode::OK);
    assert_eq!(ask("wrong").await, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn only_what_goes_over_a_network_is_packed() {
    for (access, expected) in [
        (Access::Localhost, ""),
        (Access::Token("secret".into()), ""),
        (Access::Password("correct horse".into()), "gzip"),
    ] {
        let page = request(Method::GET, "/").header(header::ACCEPT_ENCODING, "gzip, deflate");
        let answer = TestApp::with(access).send(page.body(Body::empty()).unwrap()).await;
        assert_eq!(answer.header(header::CONTENT_ENCODING), expected);
    }
}
