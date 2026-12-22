use gloo_net::http::{Method, RequestBuilder, Response};
use model::app::{ApiError, ErrorCode};
use serde::{Serialize, de::DeserializeOwned};

pub type Result<T> = std::result::Result<T, ApiError>;

pub fn encode(text: &str) -> String {
    js_sys::encode_uri_component(text).into()
}

pub async fn get<T: DeserializeOwned>(address: &str) -> Result<T> {
    answer(RequestBuilder::new(address).send().await).await
}

pub async fn post<T: DeserializeOwned>(address: &str, body: &impl Serialize) -> Result<T> {
    send(Method::POST, address, body).await
}

pub async fn put<T: DeserializeOwned>(address: &str, body: &impl Serialize) -> Result<T> {
    send(Method::PUT, address, body).await
}

pub async fn send<T: DeserializeOwned>(method: Method, address: &str, body: &impl Serialize) -> Result<T> {
    let request =
        RequestBuilder::new(address).method(method).json(body).map_err(|error| failure(&error.to_string()))?;
    answer(request.send().await).await
}

/// Sends a file as it is.
pub async fn upload<T: DeserializeOwned>(address: &str, file: &web_sys::Blob) -> Result<T> {
    let request = RequestBuilder::new(address).method(Method::POST).body(file.clone());
    answer(request.map_err(|error| failure(&error.to_string()))?.send().await).await
}

async fn answer<T: DeserializeOwned>(response: std::result::Result<Response, gloo_net::Error>) -> Result<T> {
    let response = response.map_err(|_| failure("The server does not answer. Is it still running?"))?;
    let text = response.text().await.map_err(|error| failure(&error.to_string()))?;
    if response.ok() {
        // Routes without a result answer with nothing at all.
        let text = if text.is_empty() { "null" } else { &text };
        return serde_json::from_str(text)
            .map_err(|_| failure("The server and this page are different versions. Reload the page."));
    }
    let plain = || failure(if text.is_empty() { "The server could not do that." } else { &text });
    Err(serde_json::from_str(&text).unwrap_or_else(|_| plain()))
}

fn failure(message: &str) -> ApiError {
    ApiError { code: ErrorCode::Internal, message: message.to_owned() }
}
