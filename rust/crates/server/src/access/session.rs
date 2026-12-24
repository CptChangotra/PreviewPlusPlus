//! The cookie that proves someone has signed in.
//!
//! It is derived from the secret, so it survives restarts, needs no storage, and stops
//! working the moment the password changes.

use crate::Access;
use axum::http::{HeaderMap, Uri, header};
use sha2::{Digest, Sha256};
use std::sync::OnceLock;

const NAME: &str = "previewplusplus_session";
const MAX_AGE_SECONDS: u32 = 60 * 60 * 24 * 30;

pub fn cookie(secret: &str) -> String {
    format!("{NAME}={}; Path=/; HttpOnly; SameSite=Strict; Max-Age={MAX_AGE_SECONDS}", value(secret))
}

pub fn expired_cookie() -> String {
    format!("{NAME}=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0")
}

pub fn is_valid(headers: &HeaderMap, secret: &str) -> bool {
    let cookies = headers.get_all(header::COOKIE).iter().filter_map(|cookies| cookies.to_str().ok());
    let mut offered = cookies.flat_map(|cookies| cookies.split(';')).filter_map(|cookie| cookie.trim().split_once('='));
    let expected = value(secret);
    offered.any(|(name, value)| name == NAME && is_equal(value, &expected))
}

/// Lets another program of the same user in, which found the token in the app's data folder.
pub fn has_bearer_token(access: &Access, headers: &HeaderMap) -> bool {
    let Access::Token(secret) = access else { return false };
    let offered = headers.get(header::AUTHORIZATION).and_then(|value| value.to_str().ok()?.strip_prefix("Bearer "));
    offered.is_some_and(|offered| is_equal(offered, secret))
}

/// The `?token=` the desktop window opens with.
pub fn offered_token<'a>(access: &Access, uri: &'a Uri) -> Option<&'a str> {
    if !matches!(access, Access::Token(_)) || uri.path() != "/" {
        return None;
    }
    uri.query()?.split('&').find_map(|pair| pair.strip_prefix("token="))
}

/// The same page. What else its address says, such as what to show, stays in it.
pub fn without_token(uri: &Uri) -> String {
    let rest: Vec<&str> =
        uri.query().unwrap_or_default().split('&').filter(|pair| !pair.starts_with("token=")).collect();
    if rest.is_empty() { "/".to_owned() } else { format!("/?{}", rest.join("&")) }
}

/// Compares digests, so the time taken says nothing about how much of a guess was right.
pub fn is_equal(a: &str, b: &str) -> bool {
    Sha256::digest(a) == Sha256::digest(b)
}

fn value(secret: &str) -> String {
    // A server has one secret, and every request needs its cookie.
    static KNOWN: OnceLock<(String, String)> = OnceLock::new();
    let (known, value) = KNOWN.get_or_init(|| (secret.to_owned(), derive(secret)));
    if known == secret { value.clone() } else { derive(secret) }
}

/// Many rounds make it slow to work back from a stolen cookie to a weak password.
fn derive(secret: &str) -> String {
    let mut digest = Sha256::digest(format!("previewplusplus session {secret}"));
    for _ in 0..10_000 {
        digest = Sha256::digest(digest);
    }
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}
