//! The three buttons in the upper right corner, where windows have them on Fedora. The macOS app has
//! its coloured ones on the left.

use crate::{browser, state::use_app};
use leptos::prelude::*;

const MINIMIZE: &str = "M4.500 11.500h7";
const MAXIMIZE: &str = "M4.500 4.500h7v7h-7z";
const RESTORE: &str = "M3.750 6.250h6v6h-6zM6.500 3.750h5.750v5.750";
const CLOSE: &str = "M4.500 4.500l7 7M11.500 4.500l-7 7";

/// Nothing in a browser and in full screen, where the window has no frame to begin with.
#[component]
pub fn WindowButtons() -> impl IntoView {
    let app = use_app();
    let shown = Memo::new(move |_| app.draws_frame());
    let size = Signal::derive(move || if app.is_maximized() { ("Restore", RESTORE) } else { ("Maximize", MAXIMIZE) });
    let button = move |title: Signal<&'static str>, sign: Signal<&'static str>, wish: &'static str| {
        view! {
            <button type="button" title=title aria-label=title on:click=move |_| { browser::tell_window(wish); }>
                <svg viewBox="0 0 16 16" aria-hidden="true"><path d=sign /></svg>
            </button>
        }
    };
    view! {
        <Show when=move || shown.get()>
            <div class="window-buttons" class:unfocused=move || app.is_behind() role="group" aria-label="Window">
                {button("Minimize".into(), MINIMIZE.into(), "minimize")}
                {button(Signal::derive(move || size.get().0), Signal::derive(move || size.get().1), "maximize")}
                {button("Close".into(), CLOSE.into(), "close")}
            </div>
        </Show>
    }
}
