//! The page inside the window, drawn by the system's own browser engine.

use crate::backend::Backend;
use std::path::Path;
use tao::window::Window;
use wry::{NewWindowResponse, WebContext, WebView, WebViewBuilder};

/// `cache` is where the engine may keep its files. `on_title` hears which document is in view.
pub fn show(
    window: &Window,
    backend: &Backend,
    cache: &Path,
    on_title: impl Fn(String) + 'static,
) -> anyhow::Result<WebView> {
    let mut context = WebContext::new(Some(cache.to_owned()));
    let origin = backend.origin();
    let builder = WebViewBuilder::new_with_web_context(&mut context)
        .with_url(backend.entrance())
        .with_clipboard(true)
        .with_devtools(cfg!(debug_assertions))
        .with_document_title_changed_handler(on_title)
        // The window shows the app and nothing else, whatever a document links to.
        .with_navigation_handler(move |address| address.starts_with(&format!("{origin}/")) || address == "about:blank")
        .with_new_window_req_handler(|address, _| {
            open_in_browser(&address);
            NewWindowResponse::Deny
        });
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

/// Lets the page save what it has not sent yet, as if a browser tab was being closed.
pub fn say_goodbye(page: &WebView) {
    let _ = page.evaluate_script("window.dispatchEvent(new Event('beforeunload', { cancelable: true }))");
}

/// Only websites and mail. A document must not be able to start programs through other schemes.
fn open_in_browser(address: &str) {
    if ["https://", "http://", "mailto:"].iter().any(|scheme| address.starts_with(scheme)) {
        let _ = opener::open(address);
    }
}
