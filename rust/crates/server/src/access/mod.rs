//! Who may talk to the server.
//!
//! The server can read and change documents, so three things are checked before any
//! request reaches a route: which name it was addressed by, which page it came from,
//! and whether it carries the session cookie.

mod login;
mod origin;
mod session;

pub use login::{login, logout};

use crate::{App, error::AppError};
use axum::{
    extract::{Request, State},
    http::{HeaderValue, Method, header},
    middleware::Next,
    response::{IntoResponse, Redirect, Response},
};
use model::app::ErrorCode;
use std::sync::Arc;

pub enum Access {
    /// Anyone on this computer. Safe only while the port is not reachable from outside.
    Localhost,
    /// Anyone who knows the password.
    Password(String),
    /// Only the holder of a secret, which the desktop app hands to its own window.
    Token(String),
}

impl Access {
    fn secret(&self) -> Option<&str> {
        match self {
            Self::Localhost => None,
            Self::Password(secret) | Self::Token(secret) => Some(secret),
        }
    }

    /// Whether people may come from other computers, over a network that takes its time.
    pub(crate) fn is_from_afar(&self) -> bool {
        matches!(self, Self::Password(_))
    }
}

pub async fn guard(State(app): State<Arc<App>>, request: Request, next: Next) -> Response {
    let path = request.uri().path();
    let access = &app.config.access;

    // A page elsewhere can point its own domain name at this computer. With a secret it gains
    // nothing, because the cookie belongs to the real name. Without one, only local names count.
    if access.secret().is_none() && !origin::is_local(request.headers()) {
        let message = "Without a password, the app only answers to “localhost”. \
                       Set PREVIEWPLUSPLUS_PASSWORD to use it from other computers.";
        return AppError::new(ErrorCode::Forbidden, message).into_response();
    }
    // Browsers let any page open a WebSocket to anywhere, and through ours a shell can be used.
    let is_socket = request.headers().contains_key(header::UPGRADE);
    let is_change = is_socket || !matches!(*request.method(), Method::GET | Method::HEAD);
    if is_change && !origin::is_same_site(request.headers()) {
        return AppError::new(ErrorCode::Forbidden, "The request came from another website.").into_response();
    }
    if let Some(secret) = access.secret() {
        if let Some(token) = session::offered_token(access, request.uri()) {
            if !session::is_equal(token, secret) {
                return AppError::new(ErrorCode::NotSignedIn, "The token is not valid.").into_response();
            }
            // Leaves the token out of the address from here on.
            let address = session::without_token(request.uri());
            return ([(header::SET_COOKIE, session::cookie(secret))], Redirect::to(&address)).into_response();
        }
        // The login form is part of the UI, so the UI itself is public. It contains no documents.
        let needs_session = path.starts_with("/api/") && path != "/api/login";
        let is_known =
            || session::is_valid(request.headers(), secret) || session::has_bearer_token(access, request.headers());
        if needs_session && !is_known() {
            return AppError::new(ErrorCode::NotSignedIn, "Please sign in.").into_response();
        }
    }

    let mut response = next.run(request).await;
    let headers = response.headers_mut();
    headers.insert(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    headers.insert(header::REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
    headers.insert("cross-origin-resource-policy", HeaderValue::from_static("same-origin"));
    response
}
