use leptos::prelude::*;
use wasm_bindgen::JsCast;
use web_sys::{Element, EventTarget, HtmlElement};

/// Whether typing goes into a text field, so that single-key shortcuts must stay quiet.
pub fn is_editable(target: Option<EventTarget>) -> bool {
    let element = target.and_then(|target| target.dyn_into::<HtmlElement>().ok());
    element.is_some_and(|element| {
        matches!(element.tag_name().as_str(), "INPUT" | "TEXTAREA" | "SELECT") || element.is_content_editable()
    })
}

pub fn closest(target: Option<EventTarget>, selector: &str) -> Option<HtmlElement> {
    target?.dyn_into::<Element>().ok()?.closest(selector).ok()??.dyn_into().ok()
}

pub fn copy_text(text: &str) {
    // Fails only when the page has no permission, and then there is nothing to be done.
    let _ = window().navigator().clipboard().write_text(text);
}

/// Opens an address outside the app.
pub fn open_externally(address: &str) {
    let _ = window().open_with_url_and_target_and_features(address, "_blank", "noopener");
}

/// Lets the browser download from `address` without leaving the page.
pub fn download(address: &str) {
    let Ok(link) = document().create_element("a").map(|link| link.unchecked_into::<web_sys::HtmlAnchorElement>())
    else {
        return;
    };
    link.set_href(address);
    link.set_download("");
    link.click();
}

/// Takes the focus from whatever is being written, which makes it save.
pub fn leave_field() {
    if let Some(field) = document().active_element().and_then(|field| field.dyn_into::<HtmlElement>().ok()) {
        let _ = field.blur();
    }
}

/// Gives a drag something to carry, without which some browsers do not start it. The text
/// ends up in a note when it is dropped there.
pub fn carry(event: &web_sys::DragEvent, text: &str) {
    if let Some(data) = event.data_transfer() {
        let _ = data.set_data("text/plain", text);
    }
}

pub fn pixel_ratio() -> f64 {
    window().device_pixel_ratio().max(1.0)
}

/// Types `text` at the cursor as if the user had, so that the browser's own undo covers it.
pub fn type_text(text: &str) {
    if let Ok(document) = document().dyn_into::<web_sys::HtmlDocument>() {
        let command = if text.is_empty() { "delete" } else { "insertText" };
        let _ = document.exec_command_with_show_ui_and_value(command, false, text);
    }
}

/// Whether the sidebars lie on top of the document, as on a phone. `20-frame.css` has the same limit.
pub fn is_narrow() -> bool {
    window().match_media("(width < 760px)").ok().flatten().is_some_and(|query| query.matches())
}

/// Follows the system's light or dark preference.
pub fn prefers_dark() -> Signal<bool> {
    let query = window().match_media("(prefers-color-scheme: dark)").ok().flatten();
    let dark = RwSignal::new(query.as_ref().is_some_and(web_sys::MediaQueryList::matches));
    if let Some(query) = query {
        let list = query.clone();
        let changed = wasm_bindgen::closure::Closure::<dyn Fn()>::new(move || dark.set(list.matches()));
        let _ = query.add_event_listener_with_callback("change", changed.as_ref().unchecked_ref());
        // The preference is watched for as long as the page lives.
        changed.forget();
    }
    dark.into()
}
