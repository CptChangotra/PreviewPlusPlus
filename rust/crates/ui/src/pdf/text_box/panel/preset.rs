//! Named styles.

use super::Format;
use crate::{
    browser::below,
    state::use_app,
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use uuid::Uuid;

#[component]
pub fn Presets(format: Format) -> impl IntoView {
    let app = use_app();
    let at = PopupAt::new(None);
    let renamed = RwSignal::new(None::<Uuid>);
    let settings = Memo::new(move |_| app.settings.with(|settings| settings.text_box.clone()));
    let matched = Memo::new(move |_| {
        if format.is_mixed() {
            return None;
        }
        settings.with(|settings| settings.preset_of(&format.shown()).map(|preset| (preset.id, preset.name.clone())))
    });
    let title = move || match (format.is_mixed(), matched.get()) {
        (true, _) => "Mixed".to_owned(),
        (_, Some((_, name))) => name,
        (_, None) => "Custom".to_owned(),
    };
    let is_default =
        Memo::new(move |_| !format.is_mixed() && settings.with(|settings| settings.is_default(&format.shown())));
    let make_default = move |_| {
        let mut style = untrack(|| format.shown());
        app.change_settings(|settings| {
            let chance = Uuid::new_v4();
            let notice = settings.text_box.untangle(&mut style, true, chance.as_u128() as usize);
            settings.text_box.set_default(&style, chance);
            if notice.is_some() {
                format.notice.set(notice);
            }
        });
    };
    let choices = move || {
        settings
            .get()
            .presets
            .into_iter()
            .map(|preset| {
                let is_default = settings.with_untracked(|settings| settings.default_preset == Some(preset.id));
                let label = if is_default { format!("{} (Default)", preset.name) } else { preset.name };
                let style = preset.style;
                view! {
                    <MenuItem
                        label
                        checked=Signal::derive(move || matched.get().is_some_and(|(id, _)| id == preset.id))
                        press=move |()| format.use_preset(app, style.clone())
                    />
                }
            })
            .collect_view()
    };
    let changes = move || {
        matched.get().map(|(id, name)| {
            view! {
                <MenuLine />
                <MenuItem label=format!("Rename “{name}”…") press=move |()| renamed.set(Some(id)) />
                <MenuItem
                    label=format!("Delete “{name}”")
                    danger=true
                    disabled=Signal::derive(move || settings.with(|settings| settings.presets.len() < 2))
                    press=move |()| app.change_settings(|settings| settings.text_box.delete(id))
                />
            }
        })
    };
    view! {
        <div class="format-row">
            <button
                type="button"
                class="format-choice"
                title="Choose or manage text box presets"
                on:click=move |event| at.set(below(&event))
            >
                <span>{title}</span>
                <Icon glyph=Glyph::ChevronsUpDown small=true />
            </button>
            <button
                type="button"
                title=move || if is_default.get() {
                    "Current style is already the default preset"
                } else {
                    "Save current style as default for new text boxes"
                }
                disabled=move || is_default.get() || format.is_mixed()
                on:click=make_default
            >
                "Set as new default"
            </button>
        </div>
        <Menu at>
            {choices}
            {changes}
            <MenuLine />
            <MenuItem
                label="Reset Presets to Defaults"
                press=move |()| app.change_settings(|settings| settings.text_box.reset_presets())
            />
        </Menu>
        {move || renamed.get().map(|id| view! { <Rename id renamed /> })}
    }
}

#[component]
fn Rename(id: Uuid, renamed: RwSignal<Option<Uuid>>) -> impl IntoView {
    let app = use_app();
    let name = RwSignal::new(app.settings.with_untracked(|settings| {
        let preset = settings.text_box.presets.iter().find(|preset| preset.id == id);
        preset.map(|preset| preset.name.clone()).unwrap_or_default()
    }));
    let save = move |event: ev::SubmitEvent| {
        event.prevent_default();
        let mut is_done = false;
        app.change_settings(|settings| is_done = settings.text_box.rename(id, &name.get_untracked()));
        if is_done {
            renamed.set(None);
        }
    };
    view! {
        <form class="format-row" on:submit=save>
            <input
                type="text"
                placeholder="Preset Name"
                aria-label="Preset Name"
                autofocus
                prop:value=name
                on:input=move |event| name.set(event_target_value(&event))
            />
            <button type="submit" class="primary">"Save"</button>
            <button type="button" class="plain" on:click=move |_| renamed.set(None)>"Cancel"</button>
        </form>
    }
}
