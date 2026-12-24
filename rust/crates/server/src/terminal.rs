//! A shell on one end, a window on the other. The shell lives as long as their connection.

use axum::extract::ws::{Message, WebSocket};
use model::terminal::{TerminalNews, TerminalRequest};
use shell::{Event, Options, Shell};
use tokio::sync::mpsc;

/// A window that cannot keep up would collect the output of a busy program until its memory is full.
const MAX_UNSEEN_BYTES: usize = 1024 * 1024;

pub async fn connect(mut window: WebSocket, options: Options) {
    let (tell, mut events) = mpsc::channel(16);
    let shell = match Shell::start(&options, move |event| tell.blocking_send(event).is_ok()) {
        Ok(shell) => shell,
        Err(error) => {
            let _ = window.send(news(&TerminalNews::Failed { message: format!("{error}.") })).await;
            return;
        }
    };
    let folder = options.directory.to_string_lossy().into_owned();
    let started = TerminalNews::Started { shell: shell.name().to_owned(), folder };
    if window.send(news(&started)).await.is_err() {
        return;
    }
    let mut unseen = 0;
    loop {
        tokio::select! {
            event = events.recv(), if unseen < MAX_UNSEEN_BYTES => match event {
                Some(Event::Output(bytes)) => {
                    unseen += bytes.len();
                    if window.send(Message::Binary(bytes.into())).await.is_err() {
                        return;
                    }
                }
                // Dropping the connection tells the window.
                Some(Event::Exited) | None => return,
            },
            message = window.recv() => match message {
                Some(Ok(Message::Binary(typed))) => shell.write(typed.into()),
                Some(Ok(Message::Text(request))) => match serde_json::from_str(&request) {
                    Ok(TerminalRequest::Resize { columns, rows }) => shell.resize(columns, rows),
                    Ok(TerminalRequest::Seen { bytes }) => unseen = unseen.saturating_sub(bytes),
                    Ok(TerminalRequest::WhatRuns) => {
                        let command = shell.running_command();
                        if window.send(news(&TerminalNews::Runs { command })).await.is_err() {
                            return;
                        }
                    }
                    Err(error) => tracing::warn!("The terminal asked for something unknown: {error}"),
                },
                Some(Ok(_)) => {}
                Some(Err(_)) | None => return,
            },
        }
    }
}

fn news(news: &TerminalNews) -> Message {
    Message::Text(serde_json::to_string(news).unwrap_or_default().into())
}
