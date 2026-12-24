//! The app as a whole.

use super::{Shared, blocking};
use crate::{Access, error::Result, windows::Connection};
use axum::{
    Json,
    extract::{Query, State},
    response::sse::{Event, KeepAlive, Sse},
};
use futures_util::{Stream, StreamExt};
use model::{app::Capabilities, event::ServerEvent, settings::Settings};
use serde::Deserialize;
use std::convert::Infallible;
use tokio_stream::wrappers::BroadcastStream;
use uuid::Uuid;

pub async fn capabilities(State(app): Shared) -> Result<Json<Capabilities>> {
    blocking(move || {
        Ok(Json(Capabilities {
            native_dialogs: app.config.host.is_available(),
            terminal: app.config.host.is_available(),
            ocr: ocr::is_available(),
            password: matches!(app.config.access, Access::Password(_)),
            last_workspace: app.store.last_used_workspace()?,
        }))
    })
    .await
}

pub async fn settings(State(app): Shared) -> Result<Json<Settings>> {
    blocking(move || Ok(Json(app.store.settings()?))).await
}

#[derive(Deserialize)]
pub struct From {
    window: Option<Uuid>,
}

pub async fn save_settings(State(app): Shared, Query(from): Query<From>, Json(settings): Json<Settings>) -> Result<()> {
    blocking(move || {
        app.store.save_settings(&settings)?;
        app.announce(ServerEvent::SettingsChanged { window: from.window.unwrap_or_default() });
        Ok(())
    })
    .await
}

/// A stream of [`ServerEvent`]s.
pub async fn events(
    State(app): Shared,
    Query(from): Query<From>,
) -> Sse<impl Stream<Item = std::result::Result<Event, Infallible>>> {
    let connection = from.window.map(|window| Connection::new(app.clone(), window));
    let (waiting, events) = app.listen();
    // Read after listening has begun, so that no change falls in between.
    let update = app.config.updater.state().map(|update| ServerEvent::UpdateChanged { update: Some(update) });
    let floating = app.floating.all();
    let floating = (!floating.is_empty()).then_some(ServerEvent::FloatingChanged { all: floating });
    // A window that fell behind misses events, and catches up with the next one.
    let events = BroadcastStream::new(events).filter_map(async |event| event.ok());
    let messages =
        futures_util::stream::iter(waiting.into_iter().chain(update).chain(floating)).chain(events).map(move |event| {
            // Belongs to the stream, so both end together.
            let _ = &connection;
            Ok(Event::default().json_data(event).unwrap_or_default())
        });
    Sse::new(messages).keep_alive(KeepAlive::default())
}
