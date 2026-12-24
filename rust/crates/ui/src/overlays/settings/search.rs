//! "Search": which formats Quick Open and the search look for.

use super::form::Caption;
use crate::{
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::{document::DocumentKind, settings::Settings};

#[component]
pub fn SearchKinds() -> impl IntoView {
    let app = use_app();
    let set = move |kind: DocumentKind, is_on: bool| {
        app.change_settings(|settings| {
            settings.search_kinds.retain(|known| *known != kind);
            if is_on {
                settings.search_kinds.push(kind);
            }
        });
    };
    let row = move |kind: DocumentKind| {
        let endings = kind.extensions().iter().map(|ending| format!(".{ending}")).collect::<Vec<_>>().join(", ");
        view! {
            <label class="form-row kind">
                <Icon glyph=Glyph::for_kind(kind) />
                <span>{if kind == DocumentKind::Image { "Images" } else { kind.label() }}<small>{endings}</small></span>
                <input
                    type="checkbox"
                    class="switch"
                    role="switch"
                    prop:checked=move || app.settings.with(|settings| settings.searches(kind))
                    on:change=move |event| set(kind, event_target_checked(&event))
                />
            </label>
        }
    };
    let is_default = move || {
        app.settings.with(|settings| {
            let defaults = Settings::DEFAULT_SEARCH_KINDS;
            settings.search_kinds.len() == defaults.len() && defaults.iter().all(|kind| settings.searches(*kind))
        })
    };
    let reset = move |_| app.change_settings(|s| s.search_kinds = Settings::DEFAULT_SEARCH_KINDS.to_vec());
    view! {
        <section class="form-section">
            <h3>"Search"</h3>
            <div class="form-rows">
                {DocumentKind::FILES.map(row).collect_view()}
                <Show when=move || app.settings.with(|settings| settings.search_kinds.is_empty())>
                    <p class="form-caption warning">
                        <Icon glyph=Glyph::Warning />
                        "No formats selected — Quick Open will return empty results."
                    </p>
                </Show>
                <Caption text="Choose which file formats show up in Quick Open and in the search of a workspace." />
            </div>
        </section>
        <div class="form-buttons">
            <button type="button" disabled=is_default on:click=reset>"Reset to Defaults (PDF, Markdown, EPUB)"</button>
        </div>
    }
}
