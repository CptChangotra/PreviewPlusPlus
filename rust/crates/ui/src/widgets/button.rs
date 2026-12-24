use super::{Glyph, Icon, PopupAt};
use leptos::prelude::*;

/// A button that shows only an icon. Its label appears as a tooltip and is read aloud.
#[component]
pub fn IconButton(
    #[prop(into)] glyph: Signal<Glyph>,
    #[prop(into)] label: Signal<String>,
    #[prop(into, optional)] active: Signal<bool>,
    #[prop(into, optional)] disabled: Signal<bool>,
    /// The menu that it opens. The tooltip would lie on top of that.
    #[prop(optional)]
    menu: Option<PopupAt>,
    #[prop(into)] press: Callback<web_sys::MouseEvent>,
) -> impl IntoView {
    let tooltip = move || menu.is_none_or(|menu| menu.get().is_none()).then(|| label.get());
    view! {
        <button
            type="button"
            class="icon-button"
            class:active=active
            title=tooltip
            aria-label=label
            aria-pressed=move || active.get().then_some("true")
            disabled=disabled
            on:click=move |event| press.run(event)
        >
            <Icon glyph />
        </button>
    }
}
