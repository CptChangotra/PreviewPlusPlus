use crate::support::{TestApp, request};
use axum::{
    body::Body,
    http::{Method, StatusCode, header},
};
use futures_util::{SinkExt, StreamExt};
use model::terminal::{TerminalNews, TerminalRequest};
use serde_json::json;
use std::sync::atomic::Ordering;
use tokio_tungstenite::{connect_async, tungstenite::Message};

async fn desktop() -> TestApp {
    let app = TestApp::start().await;
    app.desktop.is_there.store(true, Ordering::Relaxed);
    app
}

#[tokio::test(flavor = "multi_thread")]
async fn a_window_can_type_into_a_shell() {
    let app = desktop().await;
    app.write("a.md", "");
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    tokio::spawn(axum::serve(listener, app.router.clone()).into_future());

    let at = app.absolute("a.md");
    let (mut shell, _) =
        connect_async(format!("ws://{address}/api/terminal?at={at}&columns=80&rows=24")).await.unwrap();
    let news = |message: Message| serde_json::from_str::<TerminalNews>(message.to_text().unwrap()).unwrap();
    assert!(matches!(news(shell.next().await.unwrap().unwrap()), TerminalNews::Started { .. }));
    let ask = |request| Message::text(serde_json::to_string(&request).unwrap());
    shell.send(ask(TerminalRequest::Resize { columns: 77, rows: 11 })).await.unwrap();

    // The shell may forget what is typed before it is ready, so this asks until there is an answer.
    let (mut printed, mut answered) = (String::new(), false);
    let expected = format!("in:{} 11 77", app.documents.display());
    let waiting = async {
        while !printed.contains(&expected) || !answered {
            tokio::select! {
                () = tokio::time::sleep(std::time::Duration::from_millis(500)) => {
                    shell.send(Message::binary(&b"echo \"in\":$(pwd) $(stty size)\r"[..])).await.unwrap();
                    shell.send(ask(TerminalRequest::WhatRuns)).await.unwrap();
                }
                message = shell.next() => match message.unwrap().unwrap() {
                    Message::Binary(bytes) => {
                        shell.send(ask(TerminalRequest::Seen { bytes: bytes.len() })).await.unwrap();
                        printed += &String::from_utf8_lossy(&bytes);
                    }
                    text => answered |= matches!(news(text), TerminalNews::Runs { .. }),
                }
            }
        }
    };
    assert!(tokio::time::timeout(std::time::Duration::from_secs(20), waiting).await.is_ok(), "{expected}: {printed}");
    shell.send(Message::binary(&b"exit\r"[..])).await.unwrap();
    while let Some(Ok(Message::Binary(_) | Message::Text(_))) = shell.next().await {}
}

#[tokio::test]
async fn no_other_website_gets_a_shell() {
    let app = desktop().await;
    let ask = |origin: &str| {
        let socket = [
            (header::CONNECTION, "upgrade"),
            (header::UPGRADE, "websocket"),
            (header::SEC_WEBSOCKET_VERSION, "13"),
            (header::SEC_WEBSOCKET_KEY, "dGhlIHNhbXBsZSBub25jZQ=="),
            (header::ORIGIN, origin),
        ];
        let request = request(Method::GET, "/api/terminal?columns=80&rows=24");
        let request = socket.into_iter().fold(request, |request, (name, value)| request.header(name, value));
        request.body(Body::empty()).unwrap()
    };
    assert_eq!(app.send(ask("https://evil.example")).await.status, StatusCode::FORBIDDEN);
    // It would work, but this test has no real connection to turn into a socket.
    assert_eq!(app.send(ask("http://localhost:8080")).await.status, StatusCode::UPGRADE_REQUIRED);
}

#[tokio::test]
async fn names_in_the_output_lead_to_documents() {
    let app = desktop().await;
    app.write("a/b.md", "");
    let follow = async |name: &str| {
        app.post("/api/terminal/follow", &json!({ "name": name, "folder": app.documents }))
            .await
            .json::<Option<String>>()
    };
    assert_eq!(follow("a/b.md:3").await, Some(app.absolute("a/b.md")));
    assert_eq!(follow("a").await, None);
    assert_eq!(*app.desktop.revealed.lock().unwrap(), [app.documents.join("a")]);
}

#[tokio::test]
async fn a_server_for_browsers_has_no_terminal() {
    let app = TestApp::start().await;
    let answer = app.post("/api/terminal/follow", &json!({ "name": "a", "folder": "/" })).await;
    assert_eq!(answer.status, StatusCode::FORBIDDEN);
}
