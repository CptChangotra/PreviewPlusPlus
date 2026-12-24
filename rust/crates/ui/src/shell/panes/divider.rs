use crate::state::use_app;
use leptos::{ev, html, prelude::*};
use uuid::Uuid;
use wasm_bindgen::JsCast;

/// The line to the right of `pane`. Drag it, or focus it and use the arrow keys.
#[component]
pub fn Divider(pane: Uuid, #[prop(into)] shown: Signal<Vec<Uuid>>, container: NodeRef<html::Div>) -> impl IntoView {
    let app = use_app();
    let last_x = RwSignal::new(None::<f64>);
    let resize = move |by: f64| {
        let Some(width) = container.get_untracked().map(|container| f64::from(container.client_width())) else {
            return;
        };
        app.session.update(|session| shown.with_untracked(|shown| session.resize(pane, by, shown, width)));
    };
    let start = move |event: ev::PointerEvent| {
        if let Some(target) = event.current_target() {
            let _ = target.unchecked_into::<web_sys::Element>().set_pointer_capture(event.pointer_id());
        }
        last_x.set(Some(f64::from(event.client_x())));
    };
    let drag = move |event: ev::PointerEvent| {
        let Some(last) = last_x.get_untracked() else { return };
        let x = f64::from(event.client_x());
        resize(x - last);
        last_x.set(Some(x));
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "ArrowLeft" => resize(-20.0),
        "ArrowRight" => resize(20.0),
        _ => {}
    };
    view! {
        <div
            class="divider"
            role="separator"
            aria-orientation="vertical"
            aria-label="Resize panes"
            tabindex="0"
            on:pointerdown=start
            on:pointermove=drag
            on:pointerup=move |_| last_x.set(None)
            on:pointercancel=move |_| last_x.set(None)
            on:keydown=on_key
        ></div>
    }
}
