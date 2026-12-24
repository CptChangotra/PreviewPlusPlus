//! Small windows that float above everything, as far as the browser has them.

use leptos::prelude::*;
use wasm_bindgen::{JsCast, JsValue, closure::Closure};
use wasm_bindgen_futures::JsFuture;
use web_sys::Window;

/// Shows an address of the app in a floating window. Browsers without them open an ordinary small
/// window. `None` if the browser does not allow either.
pub async fn float(address: &str, size: (f64, f64), on_close: impl FnOnce() + 'static) -> Option<Window> {
    if let Some(floating) = float_above_all(address, size).await {
        let closed = Closure::once_into_js(on_close);
        let _ = floating.add_event_listener_with_callback("pagehide", closed.unchecked_ref());
        return Some(floating);
    }
    let features = format!("popup,width={},height={}", size.0, size.1);
    window().open_with_url_and_target_and_features(address, "", &features).ok()?
}

/// There is only one such window at a time, so a second document gets an ordinary one.
async fn float_above_all(address: &str, size: (f64, f64)) -> Option<Window> {
    let maker = get(&window(), "documentPictureInPicture")?;
    if get(&maker, "window").is_some() {
        return None;
    }
    let wanted = js_sys::Object::new();
    for (name, value) in [("width", size.0), ("height", size.1)] {
        js_sys::Reflect::set(&wanted, &name.into(), &value.into()).ok()?;
    }
    let request: js_sys::Function = get(&maker, "requestWindow")?.dyn_into().ok()?;
    let promise: js_sys::Promise = request.call1(&maker, &wanted).ok()?.dyn_into().ok()?;
    let floating: Window = JsFuture::from(promise).await.ok()?.unchecked_into();
    let page = floating.document()?;
    let frame = page.create_element("iframe").ok()?;
    frame.set_attribute("src", address).ok()?;
    frame.set_attribute("style", "position: fixed; inset: 0; width: 100%; height: 100%; border: 0").ok()?;
    page.body()?.append_child(&frame).ok()?;
    Some(floating)
}

/// A property, unless it is missing or empty.
fn get(object: &JsValue, name: &str) -> Option<JsValue> {
    js_sys::Reflect::get(object, &name.into()).ok().filter(|value| !value.is_undefined() && !value.is_null())
}

/// The part of the screen that windows can use.
pub fn screen_size() -> (f64, f64) {
    let screen = get(&window(), "screen");
    let side = |name| screen.as_ref().and_then(|screen| get(screen, name)?.as_f64());
    (side("availWidth").unwrap_or(1440.0), side("availHeight").unwrap_or(900.0))
}
