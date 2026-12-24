//! Choosing one of the installed fonts.

use super::Format;
use crate::{
    browser::below,
    state::use_app,
    widgets::{FontList, Glyph, Icon, Popup, PopupAt},
};
use leptos::{prelude::*, task::spawn_local};
use model::font::InstalledFont;
use std::sync::Arc;

#[component]
pub fn FontPicker(format: Format) -> impl IntoView {
    let app = use_app();
    let at = PopupAt::new(None);
    let font = Memo::new(move |_| format.common(|style| style.font.clone()));
    let title = move || match font.get() {
        Some(name) => app.fonts.known(&name).map_or(name, |font| font.title()),
        None => "Mixed Fonts".to_owned(),
    };
    let missing = move || font.get().filter(|name| app.fonts.is_missing(name));
    let choose = move |chosen: InstalledFont| {
        at.set(None);
        spawn_local(async move {
            // The boxes are measured right after the change.
            app.fonts.load(&chosen.name).await;
            format.change(Arc::new(move |style| style.font.clone_from(&chosen.name)));
        });
    };
    view! {
        <button
            type="button"
            class="format-choice"
            title="Choose font family and face"
            on:click=move |event| at.set(below(&event))
        >
            <span style=move || font.get().map(|name| app.fonts.css(&name))>{title}</span>
            <Icon glyph=Glyph::ChevronsUpDown small=true />
        </button>
        {move || missing().map(|name| view! {
            <p class="format-warning">
                <Icon glyph=Glyph::Warning small=true />
                {format!("Missing font “{name}” — showing fallback")}
            </p>
        })}
        <Popup at class="font-popup">
            <FontList font choose />
        </Popup>
    }
}
