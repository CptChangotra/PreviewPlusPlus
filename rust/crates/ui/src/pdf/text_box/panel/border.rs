//! The frame around the words.

use super::{
    Format,
    stepper::{Held, Stepper, short},
};
use crate::{
    state::use_app,
    widgets::{Glyph, Icon},
};
use leptos::prelude::*;
use model::pdf::TextBoxStyle;
use std::sync::Arc;

#[component]
pub fn BorderControls(format: Format) -> impl IntoView {
    let app = use_app();
    let width = move || format.common(|style| style.border);
    let is_on = Memo::new(move |_| format.common(|style| style.border > 0.0).unwrap_or(true));
    let is_dashed = Memo::new(move |_| format.common(|style| style.is_dashed).unwrap_or(false));
    let (thinnest, thickest) = TextBoxStyle::BORDERS;
    let step = move |by: f64| {
        move |held: Held| {
            let by = by * if held.shift { 2.0 } else { 0.5 };
            format.preview(Arc::new(move |style| {
                if style.border > 0.0 {
                    style.border = (((style.border + by) * 2.0).round() / 2.0).clamp(thinnest, thickest);
                }
            }));
        }
    };
    // It has this width when it is switched on again.
    let remember = move || {
        let width = untrack(|| format.shown()).border;
        if width > 0.0 {
            app.change_settings(|settings| settings.text_box.last_border = width);
        }
    };
    let done = move |()| {
        remember();
        format.keep.run(());
    };
    let toggle = move |_| {
        remember();
        let last = app.settings.with_untracked(|settings| settings.text_box.last_border);
        let width = if is_on.get_untracked() { 0.0 } else { last };
        format.change(Arc::new(move |style| style.set_border(width)));
    };
    let label = move || match (width(), is_on.get()) {
        (_, false) => "Off".to_owned(),
        (Some(width), true) => format!("{} pt", short(width)),
        (None, true) => "Mixed".to_owned(),
    };
    let toggle_dashes = move |_| {
        let is_dashed = !is_dashed.get_untracked();
        format.change(Arc::new(move |style| style.is_dashed = is_dashed && style.border > 0.0));
    };
    view! {
        <div class="format-row">
            <span>"Border"</span>
            <Stepper
                glyph=Glyph::Dash
                label="Decrease Border Width"
                help="Decrease border width (Shift = 2 pt)"
                disabled=Signal::derive(move || !is_on.get() || width().is_some_and(|width| width <= thinnest))
                step=step(-1.0)
                done
            />
            <button
                type="button"
                class="format-button format-border"
                class:active=is_on
                aria-pressed=move || is_on.get().to_string()
                title="Border on/off"
                on:click=toggle
            >
                <Icon glyph=Signal::derive(move || if is_on.get() { Glyph::Square } else { Glyph::SquareSlash }) small=true />
                {label}
            </button>
            <Stepper
                glyph=Glyph::Plus
                label="Increase Border Width"
                help="Increase border width (Shift = 2 pt)"
                disabled=Signal::derive(move || !is_on.get() || width().is_some_and(|width| width >= thickest))
                step=step(1.0)
                done
            />
        </div>
        <button
            type="button"
            class="format-button format-dashed"
            class:active=is_dashed
            aria-pressed=move || is_dashed.get().to_string()
            aria-label="Dashed Border"
            title="Toggle dashed border pattern"
            disabled=move || !is_on.get()
            on:click=toggle_dashes
        >
            <Icon glyph=Glyph::RectangleDashed small=true />
            "Dashed"
        </button>
    }
}
