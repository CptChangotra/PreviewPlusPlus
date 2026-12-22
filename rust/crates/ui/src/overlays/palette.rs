//! A text field above a list that the arrow keys move through.

use crate::{state::use_app, widgets::Dialog};
use leptos::{ev, html, prelude::*};
use std::sync::Arc;

#[derive(Clone)]
pub struct Choice {
    pub title: String,
    pub detail: String,
    /// Shown at the right, such as a page number or a shortcut.
    pub hint: String,
    pub choose: Arc<dyn Fn() + Send + Sync>,
}

impl PartialEq for Choice {
    fn eq(&self, other: &Self) -> bool {
        Arc::ptr_eq(&self.choose, &other.choose)
    }
}

#[component]
pub fn Palette(
    #[prop(into)] label: String,
    query: RwSignal<String>,
    #[prop(into)] choices: Signal<Vec<Choice>>,
    /// What to say when there is nothing to choose.
    #[prop(into)]
    empty: Signal<String>,
) -> impl IntoView {
    let app = use_app();
    let selected = RwSignal::new(0_usize);
    let list = NodeRef::<html::Ul>::new();
    Effect::new(move || {
        choices.track();
        selected.set(0);
    });
    let choose = move |index: usize| {
        if let Some(choice) = choices.with_untracked(|choices| choices.get(index).cloned()) {
            app.close_overlay();
            (choice.choose)();
        }
    };
    let step = move |by: isize| {
        let count = choices.with_untracked(Vec::len) as isize;
        if count > 0 {
            selected.update(|index| *index = (*index as isize + by).rem_euclid(count) as usize);
            let item = list.get_untracked().and_then(|list| list.children().item(selected.get_untracked() as u32));
            if let Some(item) = item {
                let nearest = web_sys::ScrollIntoViewOptions::new();
                nearest.set_block(web_sys::ScrollLogicalPosition::Nearest);
                item.scroll_into_view_with_scroll_into_view_options(&nearest);
            }
        }
    };
    let on_key = move |event: ev::KeyboardEvent| {
        match event.key().as_str() {
            "ArrowDown" => step(1),
            "ArrowUp" => step(-1),
            "Enter" => choose(selected.get_untracked()),
            _ => return,
        }
        event.prevent_default();
    };
    view! {
        <Dialog label=label.clone() class="palette" close=move |()| app.close_overlay()>
            <input
                type="search"
                role="combobox"
                aria-expanded="true"
                aria-controls="choices"
                aria-label=label.clone()
                placeholder=label
                autocomplete="off"
                spellcheck="false"
                prop:value=query
                on:input=move |event| query.set(event_target_value(&event))
                on:keydown=on_key
            />
            <ul id="choices" role="listbox" node_ref=list>
                {move || choices.get().into_iter().enumerate().map(|(index, choice)| view! {
                    <li
                        role="option"
                        class="choice"
                        class:selected=move || selected.get() == index
                        aria-selected=move || (selected.get() == index).to_string()
                        on:click=move |_| choose(index)
                    >
                        <span class="choice-title">{choice.title}</span>
                        <span class="choice-detail">{choice.detail}</span>
                        <span class="choice-hint">{choice.hint}</span>
                    </li>
                }).collect_view()}
            </ul>
            <Show when=move || choices.with(Vec::is_empty)>
                <p class="palette-empty">{empty}</p>
            </Show>
        </Dialog>
    }
}
