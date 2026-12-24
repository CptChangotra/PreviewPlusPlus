//! The window of the desktop app around the page: what is known about it, and what it is asked for.

use super::dom::prefers;
use leptos::{ev, prelude::*};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use wasm_bindgen::{JsCast, JsValue};
use wasm_bindgen_futures::JsFuture;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize)]
pub struct Frame {
    pub is_full: bool,
    pub is_maximized: bool,
    /// It fills a half or a corner of the screen.
    #[serde(default)]
    pub is_tiled: bool,
    /// Another window has the keyboard.
    #[serde(default)]
    pub is_behind: bool,
}

/// How the window is shown. The desktop app says so in an event called "frame", a browser has a
/// media query for it.
pub fn frame() -> Signal<Frame> {
    let told = told::<Frame>("frame");
    tell_window("frame");
    let is_full = prefers("(display-mode: fullscreen)");
    Signal::derive(move || {
        let told = told.get();
        Frame { is_full: told.is_full || is_full.get(), ..told }
    })
}

/// Where the files lie that were dragged over the window last. Only the desktop app tells.
pub fn carried_files() -> Signal<Vec<String>> {
    told("carried")
}

/// Sends a word to the window. A browser has nobody to hear it, and then this is false.
pub fn tell_window(word: &str) -> bool {
    let get = |object: &JsValue, name: &str| js_sys::Reflect::get(object, &name.into()).ok();
    let send = || {
        let window = get(&window(), "ipc")?;
        let post: js_sys::Function = get(&window, "postMessage")?.dyn_into().ok()?;
        post.call1(&window, &word.into()).ok()
    };
    send().is_some()
}

/// What the window prints: whatever the page shows to printers.
#[derive(Serialize)]
pub struct PrintOrder<'a> {
    /// The width and height of a sheet in points. Without them, the printer's own paper is used.
    pub paper: Option<(f64, f64)>,
    pub title: &'a str,
}

/// Has the page printed by the window, and waits until that is done with it. In a browser nobody
/// does, and this is false at once.
pub async fn print_by_window(order: PrintOrder<'_>) -> bool {
    let printed = js_sys::Promise::new(&mut |heard, _| {
        let once = web_sys::AddEventListenerOptions::new();
        once.set_once(true);
        let _ = window().add_event_listener_with_callback_and_add_event_listener_options("printed", &heard, &once);
    });
    let order = serde_json::to_string(&order).unwrap_or_default();
    let is_heard = tell_window(&format!("print {order}"));
    if is_heard {
        let _ = JsFuture::from(printed).await;
    }
    is_heard
}

/// What the desktop app said last in events of this name.
fn told<T: Default + Clone + DeserializeOwned + Send + Sync + 'static>(name: &'static str) -> Signal<T> {
    let told = RwSignal::new(T::default());
    let listener = window_event_listener(ev::Custom::<ev::CustomEvent>::new(name), move |event| {
        let text = event.detail().as_string().unwrap_or_default();
        if let Ok(news) = serde_json::from_str(&text) {
            told.set(news);
        }
    });
    on_cleanup(move || listener.remove());
    told.into()
}

/// In a browser, a page can only ask for its own content to fill the screen.
pub fn toggle_full_screen() {
    let page = document();
    if page.fullscreen_element().is_some() {
        page.exit_fullscreen();
    } else if let Some(root) = page.document_element() {
        let _ = root.request_fullscreen();
    }
}

/// Whether the event happened on something that a click or drag means something to.
pub fn is_on_control(event: &web_sys::Event) -> bool {
    const CONTROLS: &str = "button, a, input, select, .tab, [role=tab], [role=menu], [contenteditable]";
    let target = event.target().and_then(|target| target.dyn_into::<web_sys::Element>().ok());
    target.is_none_or(|target| target.closest(CONTROLS).ok().flatten().is_some())
}
