//! Picture in Picture.

use super::{
    Result,
    request::{get, post, send},
};
use gloo_net::http::Method;
use model::floating::{Floating, Followed};
use uuid::Uuid;

/// Puts it on the list. The desktop app opens its window as well.
pub async fn open_floating(floating: &Floating) -> Result<()> {
    post("/api/floating", floating).await
}

pub async fn floating(id: Uuid) -> Result<Floating> {
    get(&format!("/api/floating/{id}")).await
}

pub async fn close_floating(id: Uuid) -> Result<()> {
    send(Method::DELETE, &format!("/api/floating/{id}"), &()).await
}

/// Opens something in the window that the floating one belongs to.
pub async fn follow_from_floating(id: Uuid, followed: &Followed) -> Result<()> {
    post(&format!("/api/floating/{id}/follow"), followed).await
}
