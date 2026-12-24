//! The three buttons in the upper left corner, where the macOS app has them.

use crate::{browser, commands::Command, state::use_app};
use leptos::prelude::*;

/// Nothing in a browser and in full screen, where the window has no frame to begin with.
#[component]
pub fn WindowButtons() -> impl IntoView {
    let app = use_app();
    let shown = Memo::new(move |_| app.draws_frame());
    let button = move |name: &'static str, title: &'static str, sign: &'static str, wish: &'static str| {
        view! {
            <button type="button" class=name title=title aria-label=title on:click=move |_| { browser::tell_window(wish); }>
                <svg viewBox="0 0 12 12" aria-hidden="true"><path d=sign /></svg>
            </button>
        }
    };
    let full_title = move || Command::ToggleFullScreen.title();
    view! {
        <Show when=move || shown.get()>
            <div class="window-buttons" class:unfocused=move || app.is_behind() role="group" aria-label="Window">
                {button("close", "Close", "M3.700 3.700l4.600 4.600M8.300 3.700l-4.600 4.600", "close")}
                {button("minimize", "Minimize", "M3 6h6", "minimize")}
                {button("zoom", full_title(), "M3.500 6.700v1.800h1.800M8.500 5.300v-1.800h-1.800M3.700 8.300l1.700-1.700M8.300 3.700l-1.700 1.700", "fullscreen")}
            </div>
        </Show>
    }
}
