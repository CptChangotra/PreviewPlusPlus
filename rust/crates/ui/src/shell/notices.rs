//! The short message at the bottom of the window.

use crate::state::use_app;
use leptos::prelude::*;

#[component]
pub fn Notices() -> impl IntoView {
    let app = use_app();
    // Above the terminal, whose last line is the one being typed on.
    let bottom = move || if app.is_bottom_terminal_visible() { app.terminal_height() + 24.0 } else { 16.0 };
    view! {
        <div class="notices" role="status" aria-live="polite">
            // The key makes each message appear anew.
            <For each=move || app.notice.get() key=|notice| notice.id let(notice)>
                <p class="notice" class:error=notice.is_error style:bottom=move || format!("{}px", bottom())>
                    {notice.text}
                </p>
            </For>
        </div>
    }
}
