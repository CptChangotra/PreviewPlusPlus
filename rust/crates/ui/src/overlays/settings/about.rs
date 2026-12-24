//! "About"

use leptos::prelude::*;
use model::app::APP_NAME;

#[component]
pub fn About() -> impl IntoView {
    view! {
        <div class="about">
            <img src="/icon.png" alt="" width="92" height="92" />
            <strong>{APP_NAME}</strong>
            <span class="about-version">{format!("v{}", env!("CARGO_PKG_VERSION"))}</span>
            <p>"Built by Vaasu Changotra"</p>
        </div>
    }
}
