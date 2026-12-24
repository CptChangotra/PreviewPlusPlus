use leptos::prelude::*;
use wasm_bindgen::JsCast;
use wasm_bindgen_futures::JsFuture;

pub fn copy_text(text: &str) {
    // Fails only when the page has no permission, and then there is nothing to be done.
    let _ = window().navigator().clipboard().write_text(text);
}

/// Pastes into the field that has the keyboard, as its own shortcut would. Most browsers refuse.
pub fn paste_here() -> bool {
    let page = document().unchecked_into::<web_sys::HtmlDocument>();
    page.exec_command("paste").unwrap_or_default()
}

pub async fn pasted_text() -> Option<String> {
    JsFuture::from(window().navigator().clipboard().read_text()).await.ok()?.as_string()
}

/// Lets a drag bring a file of this computer to other places, such as the terminal or another app.
pub fn carry_file(event: &web_sys::DragEvent, path: &str) {
    if let Some(data) = event.data_transfer() {
        let _ = data.set_data("text/uri-list", &format!("file://{}", String::from(js_sys::encode_uri(path))));
    }
}

/// The files in a list of addresses, which is how desktops hand them over.
pub fn file_paths(addresses: &str) -> Vec<String> {
    let files = addresses.lines().filter_map(|line| line.trim().strip_prefix("file://"));
    let decoded = files.filter_map(|path| js_sys::decode_uri_component(path).ok()?.as_string());
    decoded.filter(|path| path.starts_with('/')).collect()
}
