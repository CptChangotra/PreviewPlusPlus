//! The browser's window or tab around the page.

use leptos::prelude::*;
use std::time::Duration;
use wasm_bindgen::JsValue;

/// Calls `listener` whenever the window gets the keyboard, until the component is gone.
pub fn on_focus(listener: impl Fn() + 'static) {
    let handle = window_event_listener(leptos::ev::focus, move |_| listener());
    on_cleanup(move || handle.remove());
}

/// The width and height of the window, kept up to date.
pub fn window_size() -> Signal<(f64, f64)> {
    let measure = || {
        let number = |value: Result<JsValue, JsValue>| value.ok().and_then(|value| value.as_f64()).unwrap_or(1200.0);
        (number(window().inner_width()), number(window().inner_height()))
    };
    let size = RwSignal::new(measure());
    let handle = window_event_listener(leptos::ev::resize, move |_| size.set(measure()));
    on_cleanup(move || handle.remove());
    size.into()
}

/// Changes what the address bar says without loading anything.
pub fn set_address(address: &str) {
    if let Ok(history) = window().history() {
        let _ = history.replace_state_with_url(&JsValue::NULL, "", Some(address));
    }
}

pub fn open_tab(address: &str) {
    let _ = window().open_with_url_and_target(address, "_blank");
}

/// Works only for tabs that a page has opened.
pub fn close_tab() {
    let _ = window().close();
}

/// Works only right after a click somewhere in the app.
pub fn come_to_front() {
    let _ = window().focus();
}

/// Seconds since 1970.
pub fn now() -> i64 {
    (js_sys::Date::now() / 1000.0) as i64
}

pub async fn pause(time: Duration) {
    let (done, waiting) = futures_util::future::AbortHandle::new_pair();
    set_timeout(move || done.abort(), time);
    let _ = futures_util::future::Abortable::new(std::future::pending::<()>(), waiting).await;
}
