//! Lists of actions.

use super::{Glyph, Icon, Popup, PopupAt, submenu::provide_submenus};
use leptos::prelude::*;

/// A popup with a list of actions.
#[component]
pub fn Menu(
    at: PopupAt,
    /// Opens upwards, for buttons at the lower edge.
    #[prop(optional)]
    above: bool,
    children: ChildrenFn,
) -> impl IntoView {
    let children = StoredValue::new(children);
    // Runs each time the menu opens, so all submenus are closed then.
    let entries = move || {
        provide_submenus();
        children.with_value(|children| children())
    };
    view! {
        <Popup at above class="menu">
            <div role="menu" on:click=move |_| at.set(None)>{entries()}</div>
        </Popup>
    }
}

#[component]
pub fn MenuItem(
    #[prop(into)] label: Signal<String>,
    #[prop(optional)] glyph: Option<Glyph>,
    /// Shows a check mark.
    #[prop(into, optional)]
    checked: Signal<bool>,
    #[prop(into, optional)] disabled: Signal<bool>,
    #[prop(into, optional)] danger: bool,
    /// Its shortcut.
    #[prop(into, optional)]
    hint: String,
    #[prop(into)] press: Callback<()>,
) -> impl IntoView {
    view! {
        <button
            type="button"
            role="menuitem"
            class="menu-item"
            class:danger=danger
            disabled=disabled
            on:click=move |_| press.run(())
        >
            <span class="menu-glyph">
                {move || checked.get().then_some(Glyph::Check).or(glyph).map(|glyph| view! { <Icon glyph=glyph /> })}
            </span>
            <span class="menu-label">{label}</span>
            <span class="menu-hint">{hint}</span>
        </button>
    }
}

#[component]
pub fn MenuLine() -> impl IntoView {
    view! { <hr class="menu-line" /> }
}
