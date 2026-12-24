//! Any colour, also a transparent one. The system's own colour chooser opens from here.

use crate::widgets::{Popup, PopupAt};
use leptos::prelude::*;
use model::pdf::Rgba;

#[component]
pub fn ColorPanel(
    at: PopupAt,
    /// The colour that it starts with.
    first: RwSignal<Rgba>,
    #[prop(into)] choose: Callback<Rgba>,
) -> impl IntoView {
    let color = RwSignal::new(Rgba::BLACK);
    Effect::new(move || color.set(first.get()));
    let set = move |changed: Rgba| {
        color.set(changed);
        choose.run(changed);
    };
    let set_hue = move |event| {
        if let Some(chosen) = Rgba::from_hex(&event_target_value(&event)) {
            // Choosing a colour for something invisible is meant to show it.
            let a = color.get_untracked().a;
            set(Rgba { a: if a > 0.0 { a } else { 1.0 }, ..chosen });
        }
    };
    let set_opacity = move |event| {
        if let Ok(percent) = event_target_value(&event).parse::<f64>() {
            set(Rgba { a: percent / 100.0, ..color.get_untracked() });
        }
    };
    view! {
        <Popup at class="color-panel">
            <label>
                <span>"Color"</span>
                <input type="color" prop:value=move || color.get().hex() on:change=set_hue />
            </label>
            <label>
                <span>"Opacity"</span>
                <input
                    type="range"
                    min="0"
                    max="100"
                    prop:value=move || (color.get().a * 100.0).round().to_string()
                    on:change=set_opacity
                />
                <output>{move || format!("{:.0} %", color.get().a * 100.0)}</output>
            </label>
        </Popup>
    }
}
