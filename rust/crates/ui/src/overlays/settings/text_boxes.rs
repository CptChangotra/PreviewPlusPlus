//! What new text boxes look like (Swift: TextBoxSettingsView.swift).

use super::form::Section;
use crate::{
    pdf::{Change, Format, FormatControls},
    state::use_app,
    widgets::Dialog,
};
use leptos::prelude::*;
use model::pdf::TextBoxPreset;

#[component]
pub fn TextBoxDefaults(#[prop(into)] close: Callback<()>) -> impl IntoView {
    let app = use_app();
    let format = Format {
        styles: Memo::new(move |_| vec![app.settings.with(|settings| settings.text_box.style.clone())]),
        apply: Callback::new(move |change: Change| {
            app.change_settings(|settings| change(&mut settings.text_box.style))
        }),
        // Every step is saved right away.
        keep: Callback::new(|()| {}),
        notice: RwSignal::new(None),
    };
    let presets = Memo::new(move |_| app.settings.with(|settings| settings.text_box.presets.clone()));
    let row = move |preset: TextBoxPreset| {
        let TextBoxPreset { id, name, style } = preset;
        let remove = (presets.with(Vec::len) > 1).then(|| {
            view! {
                <button
                    type="button"
                    class="plain danger"
                    aria-label=format!("Remove {name} preset")
                    on:click=move |_| app.change_settings(|settings| settings.text_box.delete(id))
                >
                    "Remove"
                </button>
            }
        });
        view! {
            <div class="form-row">
                <span>{name.clone()}</span>
                <button
                    type="button"
                    class="plain"
                    on:click=move |_| app.change_settings(|settings| settings.text_box.style = style.clone())
                >
                    "Use as Default"
                </button>
                {remove}
            </div>
        }
    };
    view! {
        <Dialog label="Text Box Defaults" class="text-box-defaults" close>
            <div class="settings-page">
                <Section title="Default Text Box"><FormatControls format /></Section>
                <Section title="Presets">
                    {move || presets.get().into_iter().map(row).collect_view()}
                    <div class="form-row">
                        <button
                            type="button"
                            on:click=move |_| app.change_settings(|settings| settings.text_box.reset_presets())
                        >
                            "Reset Presets to Defaults"
                        </button>
                    </div>
                </Section>
            </div>
            <div class="dialog-buttons">
                <button type="button" class="primary" on:click=move |_| close.run(())>"Done"</button>
            </div>
        </Dialog>
    }
}
