//! Panels that open at a point.

use crate::browser;
use leptos::{ev, html, portal::Portal, prelude::*};
use wasm_bindgen::JsCast;

/// Where a menu opened, in window coordinates. `None` while it is closed.
pub type PopupAt = RwSignal<Option<(f64, f64)>>;

/// Something that floats at a point and closes on the next click elsewhere.
///
/// It hangs on the page itself. Inside a blurred pill, its place would be counted from the pill.
#[component]
pub fn Popup(
    at: PopupAt,
    #[prop(optional, into)] class: String,
    /// Opens upwards, for buttons at the lower edge.
    #[prop(optional)]
    above: bool,
    children: ChildrenFn,
) -> impl IntoView {
    let children = StoredValue::new(children);
    let class = StoredValue::new(class);
    view! {
        <Show when=move || at.get().is_some()>
            <Portal>
                <PopupPanel at above class=class.get_value()>{children.with_value(|children| children())}</PopupPanel>
            </Portal>
        </Show>
    }
}

#[component]
fn PopupPanel(at: PopupAt, above: bool, class: String, children: Children) -> impl IntoView {
    let panel = NodeRef::<html::Div>::new();
    let position = RwSignal::new(at.get_untracked().unwrap_or_default());
    // Moves it back inside the window if it opened near an edge.
    Effect::new(move || {
        let (Some(panel), Some((x, y))) = (panel.get(), at.get()) else { return };
        let limit = |value: Result<wasm_bindgen::JsValue, _>| value.ok().and_then(|v| v.as_f64()).unwrap_or(f64::MAX);
        let (width, height) = (f64::from(panel.offset_width()), f64::from(panel.offset_height()));
        let y = if above { y - height } else { y };
        let x = x.min(limit(window().inner_width()) - width - 8.0).max(8.0);
        let y = y.min(limit(window().inner_height()) - height - 8.0).max(8.0);
        position.set((x, y));
        let field = panel.query_selector("[autofocus]").ok().flatten().and_then(|field| field.dyn_into().ok());
        browser::focus_in_place(field.as_ref().unwrap_or(&panel));
    });
    let before = document().active_element().and_then(|element| element.dyn_into::<web_sys::HtmlElement>().ok());
    let before = StoredValue::new_local(before);
    // Whoever was typing can go on, unless the chosen action has moved the focus.
    on_cleanup(move || {
        let is_inside = panel
            .try_get_untracked()
            .flatten()
            .is_some_and(|panel| panel.contains(document().active_element().as_deref()));
        if let Some(before) = before.try_get_value().flatten().filter(|_| is_inside) {
            browser::focus_in_place(&before);
        }
    });
    let outside = window_event_listener(ev::pointerdown, move |event| {
        let target = event.target().and_then(|target| target.dyn_into::<web_sys::Node>().ok());
        let Some(panel) = panel.get_untracked() else { return };
        // A menu that was opened from this panel comes later in the page.
        let is_own_menu = browser::closest(event.target(), ".popup").is_some_and(|other| {
            panel.compare_document_position(&other) & web_sys::Node::DOCUMENT_POSITION_FOLLOWING != 0
        });
        if !panel.contains(target.as_ref()) && !is_own_menu {
            at.set(None);
        }
    });
    on_cleanup(move || outside.remove());
    let on_key = move |event: ev::KeyboardEvent| {
        let step = match event.key().as_str() {
            "Escape" => {
                // Whatever is behind it stays as it is.
                event.stop_propagation();
                return at.set(None);
            }
            "ArrowDown" => 1,
            "ArrowUp" => -1,
            _ => return,
        };
        event.prevent_default();
        event.stop_propagation();
        if let Some(panel) = panel.get_untracked() {
            move_focus(&panel, step);
        }
    };
    view! {
        <div
            class=format!("popup {class}")
            tabindex="-1"
            node_ref=panel
            style:left=move || format!("{}px", position.get().0)
            style:top=move || format!("{}px", position.get().1)
            on:keydown=on_key
        >
            {children()}
        </div>
    }
}

fn move_focus(panel: &web_sys::HtmlElement, step: isize) {
    let Ok(items) = panel.query_selector_all("button:not(:disabled)") else { return };
    let items = (0..items.length()).filter_map(|index| items.item(index)?.dyn_into::<web_sys::HtmlElement>().ok());
    // What is in a closed submenu has no size.
    let items: Vec<_> = items.filter(|item| item.offset_width() > 0).collect();
    let current = document().active_element();
    let index = items.iter().position(|item| Some(item.as_ref()) == current.as_ref());
    let count = items.len() as isize;
    let next = index.map_or(if step > 0 { 0 } else { count - 1 }, |index| (index as isize + step).rem_euclid(count));
    if let Some(next) = items.get(next.max(0) as usize) {
        let _ = next.focus();
    }
}
