use crate::{
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::prelude::*;

#[component]
pub fn Notices() -> impl IntoView {
    let app = use_app();
    view! {
        <div class="notices" role="status" aria-live="polite">
            <div class="notice-stack">
                <For each=move || app.notices.get() key=|notice| notice.id let(notice)>
                    <div class="notice" class:error=notice.is_error>
                        <span>{notice.text}</span>
                        <IconButton glyph=Glyph::Close label="Dismiss" press=move |_| app.dismiss(notice.id) />
                    </div>
                </For>
            </div>
        </div>
    }
}
