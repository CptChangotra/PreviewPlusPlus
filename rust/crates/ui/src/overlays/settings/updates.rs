//! "Updates"

use super::form::{Caption, Section, Toggle};
use crate::state::use_app;
use leptos::prelude::*;

#[component]
pub fn Updates() -> impl IntoView {
    let app = use_app();
    let found = move || {
        app.update.with(|update| update.as_ref().map(|update| format!("Update found: version {}.", update.version)))
    };
    view! {
        <Section title="Automatic Updates">
            <Toggle label="Automatically check for updates" get=|s| s.check_for_updates set=|s, on| s.check_for_updates = on />
            <Caption text="Asks GitHub once a day for the newest version. Nothing is installed without asking you, and nothing about you is sent." />
            {move || found().map(|text| view! { <Caption text /> })}
        </Section>
        <div class="form-buttons">
            <button type="button" on:click=move |_| app.check_for_updates()>"Check Now"</button>
        </div>
    }
}
