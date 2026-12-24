//! Signatures that are kept, and the fonts of the computer that the files are on.

use super::{
    Result, encode,
    request::{convert, get, post, send},
};
use gloo_net::http::Method;
use model::{
    font::InstalledFont,
    pdf::{NewSignature, SavedSignature},
};
use uuid::Uuid;

pub async fn signatures() -> Result<Vec<SavedSignature>> {
    get("/api/signatures").await
}

pub async fn add_signature(signature: &NewSignature) -> Result<SavedSignature> {
    post("/api/signatures", signature).await
}

pub async fn delete_signature(id: Uuid) -> Result<()> {
    send(Method::DELETE, &format!("/api/signatures/{id}"), &()).await
}

/// Takes the paper out of a picture of a signature. The answer is a PNG.
pub async fn read_signature(picture: &web_sys::Blob) -> Result<Vec<u8>> {
    convert("/api/signatures/import", picture).await
}

pub async fn fonts() -> Result<Vec<InstalledFont>> {
    get("/api/fonts").await
}

/// The font that text is written with if the one called `name` is missing.
pub async fn stand_in_font(name: &str) -> Result<InstalledFont> {
    get(&format!("{}/stand-in", font_url(name))).await
}

pub fn font_url(name: &str) -> String {
    format!("/api/fonts/{}", encode(name))
}
