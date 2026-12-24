//! How large the letters are.

use super::{
    Format,
    stepper::{Held, Stepper, short},
};
use crate::{browser::leave_field, widgets::Glyph};
use leptos::prelude::*;
use model::pdf::TextBoxStyle;
use std::sync::Arc;

#[component]
pub fn SizeControls(format: Format) -> impl IntoView {
    let size = move || format.common(|style| style.size);
    let step = move |by: f64| {
        move |held: Held| {
            let by = by
                * if held.shift {
                    10.0
                } else if held.alt {
                    0.5
                } else {
                    1.0
                };
            format.preview(Arc::new(move |style| style.size = TextBoxStyle::valid_size(style.size + by)));
        }
    };
    let done = move |()| format.keep.run(());
    let shown = move || size().map_or_else(|| "—".to_owned(), short);
    let choose = move |event: leptos::ev::Event| {
        let field = event_target::<web_sys::HtmlInputElement>(&event);
        if let Ok(size) = field.value().trim().replace(',', ".").parse::<f64>() {
            format.change(Arc::new(move |style| style.size = TextBoxStyle::valid_size(size)));
        }
        field.set_value(&untrack(shown));
    };
    view! {
        <div class="format-row">
            <span>"Size"</span>
            <Stepper
                glyph=Glyph::Dash
                label="Decrease Font Size"
                help="Decrease font size (Alt = 0.5 pt, Shift = 10 pt)"
                disabled=Signal::derive(move || size().is_some_and(|size| size <= TextBoxStyle::SIZES.0))
                step=step(-1.0)
                done
            />
            <input
                type="text"
                inputmode="decimal"
                class="format-size"
                aria-label="Font Size"
                prop:value=shown
                on:change=choose
                on:keydown=|event| if event.key() == "Enter" { leave_field() }
            />
            <Stepper
                glyph=Glyph::Plus
                label="Increase Font Size"
                help="Increase font size (Alt = 0.5 pt, Shift = 10 pt)"
                disabled=Signal::derive(move || size().is_some_and(|size| size >= TextBoxStyle::SIZES.1))
                step=step(1.0)
                done
            />
        </div>
    }
}
