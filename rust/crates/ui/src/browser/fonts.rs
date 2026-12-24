//! Fonts and letters.

use leptos::prelude::*;
use wasm_bindgen::{JsCast, JsValue};
use wasm_bindgen_futures::JsFuture;

/// Calls a function of the page that this library has no name for.
fn call(target: &JsValue, name: &str, arguments: &[JsValue]) -> Option<JsValue> {
    let function = js_sys::Reflect::get(target, &name.into()).ok()?.dyn_into::<js_sys::Function>().ok()?;
    let found = js_sys::Reflect::apply(&function, target, &arguments.iter().collect()).ok()?;
    (!found.is_null() && !found.is_undefined()).then_some(found)
}

/// Fetches a font that the style sheets of the page know.
pub async fn load_font(family: &str) {
    let fonts = js_sys::Reflect::get(&document(), &"fonts".into()).unwrap_or(JsValue::NULL);
    if let Some(loading) = call(&fonts, "load", &[format!("16px \"{family}\"").into()]) {
        let _ = JsFuture::from(loading.unchecked_into::<js_sys::Promise>()).await;
    }
}

/// The number of the letter at a point of the window, counted in the piece of text that it is in.
pub fn caret_at(x: f64, y: f64) -> Option<u32> {
    let page = document();
    let number = |found: JsValue, name: &str| js_sys::Reflect::get(&found, &name.into()).ok()?.as_f64();
    let point = [x.into(), y.into()];
    let at = call(&page, "caretPositionFromPoint", &point).and_then(|found| number(found, "offset"));
    at.or_else(|| call(&page, "caretRangeFromPoint", &point).and_then(|found| number(found, "startOffset")))
        .map(|at| at as u32)
}
