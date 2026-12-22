use super::{Access, session};
use crate::{
    App,
    error::{AppError, Result},
};
use axum::{
    Json,
    extract::State,
    http::{HeaderName, header},
};
use model::app::ErrorCode;
use serde::Deserialize;
use std::{sync::Arc, time::Duration};
use tokio::sync::Mutex;

/// Guesses wait for each other, which limits everyone together to about one per second.
static ONE_AT_A_TIME: Mutex<()> = Mutex::const_new(());
const PENALTY: Duration = Duration::from_secs(1);

#[derive(Deserialize)]
pub struct Login {
    password: String,
}

type SetCookie = [(HeaderName, String); 1];

pub async fn login(State(app): State<Arc<App>>, Json(login): Json<Login>) -> Result<SetCookie> {
    let Access::Password(password) = &app.config.access else {
        return Err(AppError::new(ErrorCode::Invalid, "This app has no password."));
    };
    let _turn = ONE_AT_A_TIME.lock().await;
    if !session::is_equal(&login.password, password) {
        tokio::time::sleep(PENALTY).await;
        return Err(AppError::new(ErrorCode::NotSignedIn, "That is not the password."));
    }
    Ok([(header::SET_COOKIE, session::cookie(password))])
}

pub async fn logout() -> SetCookie {
    [(header::SET_COOKIE, session::expired_cookie())]
}
