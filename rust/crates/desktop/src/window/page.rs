//! The page inside a window, drawn by the system's own browser engine.

use serde::Serialize;
use std::path::PathBuf;
use tao::window::Window;
use wry::{NewWindowResponse, WebContext, WebView, WebViewBuilder};

/// A page that stays within `origin`.
pub fn builder<'a>(context: &'a mut WebContext, origin: &str, address: &str) -> WebViewBuilder<'a> {
    let origin = format!("{origin}/");
    WebViewBuilder::new_with_web_context(context)
        .with_url(address)
        .with_clipboard(true)
        .with_devtools(cfg!(debug_assertions))
        // The window shows the app and nothing else, whatever a document links to.
        .with_navigation_handler(move |address| address.starts_with(&origin) || address == "about:blank")
        .with_new_window_req_handler(|address, _| {
            open_in_browser(&address);
            NewWindowResponse::Deny
        })
}

/// Fills the window with the page.
pub fn put(builder: WebViewBuilder<'_>, window: &Window) -> anyhow::Result<WebView> {
    #[cfg(target_os = "linux")]
    {
        use tao::platform::unix::WindowExtUnix;
        use wry::WebViewBuilderExtUnix;
        let container = window.default_vbox().ok_or_else(|| anyhow::anyhow!("The window has no room for the page"))?;
        Ok(builder.build_gtk(container)?)
    }
    #[cfg(not(target_os = "linux"))]
    Ok(builder.build(window)?)
}

/// Asks as a browser does when a tab is being closed. Only a clear no keeps the window.
pub fn ask_to_leave(page: &WebView, answer: impl Fn(bool) + Send + 'static) {
    let question = "window.dispatchEvent(new Event('beforeunload', { cancelable: true }))";
    let _ = page.evaluate_script_with_callback(question, move |said| answer(said.trim() != "false"));
}

/// Tells the page some news, in an event with this name.
pub fn tell(page: &WebView, name: &str, news: &impl Serialize) {
    let news = serde_json::to_string(news).unwrap_or_default();
    // The page reads the text once more, hence the text of a text.
    let detail = serde_json::to_string(&news).unwrap_or_default();
    let _ = page.evaluate_script(&format!("window.dispatchEvent(new CustomEvent('{name}', {{ detail: {detail} }}))"));
}

/// Hears which files are dragged over the page. The page itself only learns their names.
#[cfg(target_os = "linux")]
pub fn watch_drags(page: &WebView, carried: impl Fn(Vec<PathBuf>) + 'static) {
    use gtk::prelude::*;
    use wry::WebViewExtUnix;
    page.webview().connect_drag_data_received(move |_, _, _, _, data, _, _| {
        let uris = data.uris();
        let paths: Vec<PathBuf> =
            uris.iter().filter_map(|uri| Some(gtk::glib::filename_from_uri(uri).ok()?.0)).collect();
        if !paths.is_empty() {
            carried(paths);
        }
    });
}

#[cfg(not(target_os = "linux"))]
pub fn watch_drags(_: &WebView, _: impl Fn(Vec<PathBuf>) + 'static) {}

/// Tells the page that the button of the mouse is up again. The system keeps the pointer to itself while
/// it moves a window, so the page would hold on to the button and overlook the next press.
#[cfg(target_os = "linux")]
pub fn let_go(page: &WebView) {
    use gtk::{gdk, glib::translate::*, prelude::*};
    use wry::WebViewExtUnix;
    let view = page.webview();
    let pointer = view.display().default_seat().and_then(|seat| seat.pointer());
    let (Some(window), Some(pointer)) = (view.window(), pointer) else { return };
    let (_, x, y, _) = window.device_position_double(&pointer);
    let (_, left, top) = window.origin();
    let mut event = gdk::Event::new(gdk::EventType::ButtonRelease);
    event.set_device(Some(&pointer));
    if let Some(release) = event.downcast_mut::<gdk::EventButton>() {
        let release = release.as_mut();
        // The event frees the window it is given.
        release.window = window.to_glib_full();
        release.button = gdk::ffi::GDK_BUTTON_PRIMARY as u32;
        release.state = gdk::ffi::GDK_BUTTON1_MASK;
        (release.x, release.y) = (x, y);
        (release.x_root, release.y_root) = (x + f64::from(left), y + f64::from(top));
    }
    view.event(&event);
}

#[cfg(not(target_os = "linux"))]
pub fn let_go(_: &WebView) {}

/// Only websites and mail. A document must not be able to start programs through other schemes.
fn open_in_browser(address: &str) {
    if ["https://", "http://", "mailto:"].iter().any(|scheme| address.starts_with(scheme)) {
        let _ = opener::open(address);
    }
}
