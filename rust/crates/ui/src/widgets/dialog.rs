use crate::browser;
use leptos::{ev, html, prelude::*};

/// A panel above everything else. Escape and a click beside it close it.
#[component]
pub fn Dialog(
    #[prop(into)] label: String,
    #[prop(into, optional)] class: String,
    #[prop(into)] close: Callback<()>,
    children: Children,
) -> impl IntoView {
    let panel = NodeRef::<html::Div>::new();
    // What had the keyboard before gets it back.
    let before = StoredValue::new_local(document().active_element());
    Effect::new(move || {
        if let Some(panel) = panel.get() {
            let find = |selector| panel.query_selector(selector).ok().flatten();
            let first = find("[autofocus]").or_else(|| find("input, textarea, button:not(:disabled)"));
            let target = first.map_or((*panel).clone(), wasm_bindgen::JsCast::unchecked_into::<web_sys::HtmlElement>);
            browser::take_keyboard(target, |_| {});
        }
    });
    on_cleanup(move || {
        before.try_with_value(|before| {
            if let Some(element) = before.as_ref().and_then(wasm_bindgen::JsCast::dyn_ref::<web_sys::HtmlElement>) {
                let _ = element.focus();
            }
        });
    });
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "Escape" => {
            event.stop_propagation();
            close.run(());
        }
        "Tab" => keep_focus_inside(&event, panel),
        _ => {}
    };
    view! {
        <div class="backdrop" on:mousedown=move |event| if event.target() == event.current_target() { close.run(()) }>
            <div class=format!("dialog {class}") role="dialog" aria-modal="true" aria-label=label tabindex="-1" node_ref=panel on:keydown=on_key>
                {children()}
            </div>
        </div>
    }
}

fn keep_focus_inside(event: &ev::KeyboardEvent, panel: NodeRef<html::Div>) {
    let Some(panel) = panel.get_untracked() else { return };
    let Ok(stops) = panel.query_selector_all("button:not(:disabled), input, textarea, select, [href]") else { return };
    let stop = |index: u32| stops.item(index).map(wasm_bindgen::JsCast::unchecked_into::<web_sys::HtmlElement>);
    let (first, last) = (stop(0), stop(stops.length().saturating_sub(1)));
    let current = document().active_element();
    let is_at = |edge: &Option<web_sys::HtmlElement>| edge.as_deref() == current.as_ref();
    let next = if event.shift_key() && is_at(&first) {
        last
    } else if !event.shift_key() && is_at(&last) {
        first
    } else {
        return;
    };
    event.prevent_default();
    if let Some(next) = next {
        let _ = next.focus();
    }
}
