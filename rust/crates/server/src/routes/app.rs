//! The app as a whole.

use super::{Shared, blocking};
use crate::{Access, error::Result};
use axum::{
    Json,
    extract::State,
    response::sse::{Event, KeepAlive, Sse},
};
use futures_util::{Stream, StreamExt};
use model::{app::Capabilities, event::ServerEvent, settings::Settings};
use std::convert::Infallible;
use tokio_stream::wrappers::BroadcastStream;

pub async fn capabilities(State(app): Shared) -> Result<Json<Capabilities>> {
    blocking(move || {
        Ok(Json(Capabilities {
            native_dialogs: app.config.host.is_available(),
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

pub async fn save_settings(State(app): Shared, Json(settings): Json<Settings>) -> Result<()> {
    blocking(move || Ok(app.store.save_settings(&settings)?)).await
}

/// A stream of [`ServerEvent`]s.
pub async fn events(State(app): Shared) -> Sse<impl Stream<Item = std::result::Result<Event, Infallible>>> {
    let (waiting, events) = app.listen();
    // Read after listening has begun, so that no change falls in between.
    let update = app.config.updater.state().map(|update| ServerEvent::UpdateChanged { update: Some(update) });
    // A window that fell behind misses events, and catches up with the next one.
    let events = BroadcastStream::new(events).filter_map(async |event| event.ok());
    let messages = futures_util::stream::iter(waiting.into_iter().chain(update))
        .chain(events)
        .map(|event| Ok(Event::default().json_data(event).unwrap_or_default()));
    Sse::new(messages).keep_alive(KeepAlive::default())
}
