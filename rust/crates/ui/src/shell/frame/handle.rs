//! Moving the window by the empty parts of its upper edge, and making it large with a double click
//! (Swift: WorkspaceWindow.sendEvent, canDragWindow).

use crate::{browser, state::use_app};
use leptos::{ev, prelude::*};

/// The parts of the window that work like a title bar.
const BARS: &str = ".island-header, .tab-bar";
/// How far the window reaches beyond them, as `--gap` says, and their outline. On a maximized window,
/// this is where the pointer stops at the top of the screen.
const GAP: i32 = 7;
/// A click that shakes a little is still a click.
const SLACK: i32 = 4;

/// Listens for as long as the component lives.
pub fn use_handle() {
    let app = use_app();
    let start = StoredValue::new(None::<(i32, i32)>);
    let is_on_bar = move |event: &web_sys::MouseEvent| {
        let parts = if event.client_y() < GAP { ".window" } else { BARS };
        let is_bar = browser::closest(event.target(), parts).is_some();
        untrack(|| app.draws_frame()) && event.button() == 0 && is_bar && !browser::is_on_control(event)
    };
    let pressed = window_event_listener(ev::pointerdown, move |event| {
        start.set_value(is_on_bar(&event).then(|| (event.client_x(), event.client_y())));
    });
    let moved = window_event_listener(ev::pointermove, move |event| {
        let Some((x, y)) = start.get_value().filter(|_| event.buttons() == 1) else { return };
        if (event.client_x() - x).abs().max((event.client_y() - y).abs()) >= SLACK {
            start.set_value(None);
            browser::tell_window("drag");
        }
    });
    let clicked = window_event_listener(ev::dblclick, move |event| {
        if is_on_bar(&event) {
            browser::tell_window("maximize");
        }
    });
    on_cleanup(move || {
        pressed.remove();
        moved.remove();
        clicked.remove();
    });
}
