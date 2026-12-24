//! A window whose frame is drawn by its page, which has the buttons and works like a title bar at its
//! upper edge. The page says what the pointer does there, and hears how the window is shown.

use super::{memory::Size, page, printer::Order};
use serde::Serialize;
use tao::window::{Fullscreen, Window, WindowBuilder};
use wry::WebView;

/// What the page says.
#[derive(Clone, Debug, PartialEq)]
pub enum Wish {
    /// To follow the pointer.
    Drag,
    Minimize,
    /// To fill the screen but for its panels, or to go back.
    Maximize,
    FullScreen,
    Close,
    /// To print what the page has prepared.
    Print(Order),
    /// To know how the window is shown.
    Tell,
}

impl Wish {
    pub fn understand(message: &str) -> Option<Self> {
        if let Some(order) = message.strip_prefix("print ") {
            return serde_json::from_str(order).ok().map(Self::Print);
        }
        Some(match message {
            "drag" => Self::Drag,
            "minimize" => Self::Minimize,
            "maximize" => Self::Maximize,
            "fullscreen" => Self::FullScreen,
            "close" => Self::Close,
            "frame" => Self::Tell,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub struct Shown {
    pub is_full: bool,
    pub is_maximized: bool,
    /// It fills a half or a corner of the screen.
    pub is_tiled: bool,
    /// Another window has the keyboard.
    pub is_behind: bool,
}

impl Shown {
    pub fn tell(self, page: &WebView) {
        page::tell(page, "frame", &self);
    }
}

/// Before the window is built.
pub fn prepare(builder: WindowBuilder, size: Size) -> WindowBuilder {
    let builder = builder.with_fullscreen(size.is_full_screen.then_some(Fullscreen::Borderless(None)));
    // On Linux the system draws the shadow of a window only as long as that has a frame.
    if cfg!(target_os = "linux") {
        // It is shown once its frame is out of the way.
        builder.with_visible(false)
    } else {
        builder.with_decorations(false)
    }
}

/// Takes the title bar off, which leaves the shadow and the edges that change the size.
/// `changed` hears about every other way in which the window is shown.
#[cfg(target_os = "linux")]
pub fn dress(window: &Window, changed: impl Fn(Shown) + 'static) {
    use gtk::{gdk::WindowState, prelude::*};
    use tao::platform::unix::WindowExtUnix;

    // The page has corners of 14 pixels. In points they grow with the size of text on the desktop, as the page does.
    const LOOK: &str = "
        window.csd, window.solid-csd { background: none; }
        window.csd > decoration { border-radius: 10.5pt; }
        window.maximized > decoration, window.fullscreen > decoration, window.tiled > decoration { border-radius: 0; }
    ";
    let window = window.gtk_window();
    let look = gtk::CssProvider::new();
    if look.load_from_data(LOOK.as_bytes()).is_ok()
        && let Some(screen) = gtk::prelude::GtkWindowExt::screen(window)
    {
        gtk::StyleContext::add_provider_for_screen(&screen, &look, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION);
    }
    window.set_titlebar(Some(&gtk::EventBox::new()));
    window.connect_window_state_event(move |window, event| {
        let state = event.new_window_state();
        changed(Shown {
            is_full: state.contains(WindowState::FULLSCREEN),
            is_maximized: state.contains(WindowState::MAXIMIZED),
            is_tiled: state.contains(WindowState::TILED),
            is_behind: !window.is_active(),
        });
        gtk::glib::Propagation::Proceed
    });
    window.show_all();
}

#[cfg(not(target_os = "linux"))]
pub fn dress(_: &Window, _: impl Fn(Shown) + 'static) {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_known_words_move_the_window() {
        assert_eq!(Wish::understand("drag"), Some(Wish::Drag));
        assert_eq!(Wish::understand("fullscreen"), Some(Wish::FullScreen));
        assert_eq!(Wish::understand("resize n"), None);
        let order = Order { paper: Some((612.0, 792.0)), title: "Long".into() };
        assert_eq!(Wish::understand(r#"print {"paper":[612.0,792.0],"title":"Long"}"#), Some(Wish::Print(order)));
        assert_eq!(Wish::understand("print me"), None);
    }
}
