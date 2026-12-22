//! Shows the suggestions.

use super::{Completion, Suggestion};
use crate::notes::{editor::Editor, math::draw_pictures};
use leptos::{html, prelude::*, task::spawn_local};
use wasm_bindgen::JsCast;

/// The list is never higher than this. `65-formulas.css` has the same limit.
const HEIGHT: f64 = 330.0;
/// A line of text, which the list must not cover when it opens above the cursor.
const LINE: f64 = 30.0;

#[component]
pub fn CompletionList(editor: Editor) -> impl IntoView {
    let completion = editor.completion;
    let list = NodeRef::<html::Ul>::new();
    let has_suggestions = Memo::new(move |_| completion.suggestions.with(|suggestions| !suggestions.is_empty()));
    let position = move || {
        let (x, y) = completion.position.get();
        let height = window().inner_height().ok().and_then(|height| height.as_f64()).unwrap_or(f64::MAX);
        let x = format!("left: min({x}px, 100vw - 380px)");
        if y + HEIGHT > height && y > HEIGHT {
            format!("{x}; bottom: {}px", height - y + LINE)
        } else {
            format!("{x}; top: {}px", y + 4.0)
        }
    };
    Effect::new(move || {
        completion.suggestions.track();
        // The rows are put on the page after this.
        set_timeout(
            move || {
                if let Some(list) = list.get_untracked() {
                    spawn_local(async move { draw_pictures(&list).await });
                }
            },
            std::time::Duration::ZERO,
        );
    });
    Effect::new(move || {
        let selected = completion.selected.get();
        if let (Some(list), Some(index)) = (list.get(), selected) {
            reveal(&list, index);
        }
    });
    view! {
        <Show when=move || has_suggestions.get()>
            <ul class="popup completion" role="listbox" style=position node_ref=list>
                {move || completion.suggestions.get().into_iter().enumerate().map(|(index, suggestion)| view! {
                    <Row editor completion index suggestion />
                }).collect_view()}
            </ul>
        </Show>
    }
}

#[component]
fn Row(editor: Editor, completion: Completion, index: usize, suggestion: Suggestion) -> impl IntoView {
    let is_selected = move || completion.selected.get() == Some(index);
    view! {
        <li
            role="option"
            class="choice"
            class:selected=is_selected
            aria-selected=move || is_selected().to_string()
            // A click would take the focus from the editor, which closes the list before it is chosen.
            on:mousedown=move |event| {
                event.prevent_default();
                completion.choose(editor, index);
            }
        >
            {suggestion.picture.map(|latex| view! { <span class="choice-picture" data-latex=latex></span> })}
            <span class="choice-title">{suggestion.label}</span>
            <span class="choice-detail">{suggestion.detail}</span>
        </li>
    }
}

/// Scrolls the list just as far as needed.
fn reveal(list: &web_sys::HtmlElement, index: usize) {
    let Some(row) = list.children().item(index as u32) else { return };
    let Ok(row) = row.dyn_into::<web_sys::HtmlElement>() else { return };
    let (top, bottom) = (row.offset_top(), row.offset_top() + row.offset_height());
    if top < list.scroll_top() {
        list.set_scroll_top(top);
    } else if bottom > list.scroll_top() + list.client_height() {
        list.set_scroll_top(bottom - list.client_height());
    }
}
