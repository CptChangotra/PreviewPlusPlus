//! Rows of a settings page: a name at the left and what changes it at the right.

use crate::state::use_app;
use leptos::prelude::*;
use model::settings::Settings;

/// Rows that belong together, below a title.
#[component]
pub fn Section(title: &'static str, children: Children) -> impl IntoView {
    view! {
        <section class="form-section">
            <h3>{title}</h3>
            <div class="form-rows">{children()}</div>
        </section>
    }
}

/// Explains the rows above it.
#[component]
pub fn Caption(#[prop(into)] text: String) -> impl IntoView {
    view! { <p class="form-caption">{text}</p> }
}

#[component]
pub fn Toggle(
    #[prop(into)] label: String,
    /// Shown while the mouse rests on it.
    #[prop(optional)]
    hint: &'static str,
    /// Shown below the label.
    #[prop(optional)]
    note: &'static str,
    get: impl Fn(&Settings) -> bool + Send + Sync + 'static,
    set: impl Fn(&mut Settings, bool) + 'static,
) -> impl IntoView {
    let app = use_app();
    view! {
        <label class="form-row" title=hint>
            <span>{label}{(!note.is_empty()).then(|| view! { <small>{note}</small> })}</span>
            <input
                type="checkbox"
                class="switch"
                role="switch"
                prop:checked=move || app.settings.with(&get)
                on:change=move |event| {
                    let is_on = event_target_checked(&event);
                    app.change_settings(|settings| set(settings, is_on));
                }
            />
        </label>
    }
}

/// One of several options.
#[component]
pub fn Pick<T: Copy + PartialEq + Send + Sync + 'static>(
    #[prop(into)] label: String,
    #[prop(optional)] hint: &'static str,
    #[prop(into)] options: Vec<(T, &'static str)>,
    get: impl Fn(&Settings) -> T + Send + Sync + 'static,
    set: impl Fn(&mut Settings, T) + 'static,
) -> impl IntoView {
    let app = use_app();
    let values = options.iter().map(|(value, _)| *value).collect::<Vec<_>>();
    let known = values.clone();
    let current = Memo::new(move |_| {
        let value = app.settings.with(&get);
        known.iter().position(|option| *option == value).unwrap_or(0)
    });
    let choose = move |event| {
        if let Some(value) = event_target_value(&event).parse::<usize>().ok().and_then(|index| values.get(index)) {
            app.change_settings(|settings| set(settings, *value));
        }
    };
    view! {
        <label class="form-row" title=hint>
            <span>{label}</span>
            <select on:change=choose prop:value=move || current.get().to_string()>
                {options.into_iter().enumerate().map(|(index, (_, label))| view! {
                    <option value=index.to_string() selected=move || current.get() == index>{label}</option>
                }).collect_view()}
            </select>
        </label>
    }
}

/// A number between two others. The label says which one it is.
#[component]
pub fn Slide(
    label: impl Fn(u16) -> String + Send + Sync + 'static,
    range: (u16, u16),
    #[prop(default = 1)] step: u16,
    get: impl Fn(&Settings) -> u16 + Copy + Send + Sync + 'static,
    set: impl Fn(&mut Settings, u16) + 'static,
) -> impl IntoView {
    let app = use_app();
    view! {
        <label class="form-row">
            <span>{move || label(app.settings.with(get))}</span>
            <input
                type="range"
                min=range.0.to_string()
                max=range.1.to_string()
                step=step.to_string()
                prop:value=move || app.settings.with(get).to_string()
                on:input=move |event| {
                    if let Ok(value) = event_target_value(&event).parse() {
                        app.change_settings(|settings| set(settings, value));
                    }
                }
            />
        </label>
    }
}
