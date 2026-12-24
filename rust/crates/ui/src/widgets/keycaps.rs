use leptos::prelude::*;

/// A shortcut, with each key on a cap of its own. Nothing without keys.
#[component]
pub fn Keycaps(#[prop(into)] keys: Signal<Vec<String>>) -> impl IntoView {
    view! {
        <Show when=move || keys.with(|keys| !keys.is_empty())>
            <span class="keys" aria-hidden="true">
                {move || keys.get().into_iter().map(|key| view! { <kbd class="key">{key}</kbd> }).collect_view()}
            </span>
        </Show>
    }
}
