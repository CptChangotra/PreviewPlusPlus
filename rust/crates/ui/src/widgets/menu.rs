use super::{Glyph, Icon};
use leptos::{ev, html, prelude::*};

/// Where a menu opened, in window coordinates. `None` while it is closed.
pub type PopupAt = RwSignal<Option<(f64, f64)>>;

/// Something that floats at a point and closes on the next click elsewhere.
#[component]
pub fn Popup(at: PopupAt, #[prop(optional, into)] class: String, children: ChildrenFn) -> impl IntoView {
    let children = StoredValue::new(children);
    let class = StoredValue::new(class);
    view! {
        <Show when=move || at.get().is_some()>
            <PopupPanel at class=class.get_value()>{children.with_value(|children| children())}</PopupPanel>
        </Show>
    }
}

#[component]
fn PopupPanel(at: PopupAt, class: String, children: Children) -> impl IntoView {
    let panel = NodeRef::<html::Div>::new();
    let position = RwSignal::new(at.get_untracked().unwrap_or_default());
    // Moves it back inside the window if it opened near an edge.
    Effect::new(move || {
        let (Some(panel), Some((x, y))) = (panel.get(), at.get()) else { return };
        let limit = |value: Result<wasm_bindgen::JsValue, _>| value.ok().and_then(|v| v.as_f64()).unwrap_or(f64::MAX);
        let (width, height) = (f64::from(panel.offset_width()), f64::from(panel.offset_height()));
        let x = x.min(limit(window().inner_width()) - width - 8.0).max(8.0);
        let y = y.min(limit(window().inner_height()) - height - 8.0).max(8.0);
        position.set((x, y));
        let _ = panel.focus();
    });
    let outside = window_event_listener(ev::pointerdown, move |event| {
        let target = event.target().and_then(|target| wasm_bindgen::JsCast::dyn_into::<web_sys::Node>(target).ok());
        if panel.get_untracked().is_some_and(|panel| !panel.contains(target.as_ref())) {
            at.set(None);
        }
    });
    on_cleanup(move || outside.remove());
    let on_key = move |event: ev::KeyboardEvent| {
        let step = match event.key().as_str() {
            "Escape" => return at.set(None),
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

fn move_focus(panel: &web_sys::HtmlElement, step: i32) {
    let Ok(items) = panel.query_selector_all("button:not(:disabled)") else { return };
    let current = document().active_element();
    let item = |index: i32| items.item(index as u32).map(wasm_bindgen::JsCast::unchecked_into::<web_sys::HtmlElement>);
    let count = items.length() as i32;
    let index = (0..count).find(|index| item(*index).as_deref() == current.as_ref());
    let next = index.map_or(if step > 0 { 0 } else { count - 1 }, |index| (index + step).rem_euclid(count.max(1)));
    if let Some(next) = item(next) {
        let _ = next.focus();
    }
}

/// A popup with a list of actions.
#[component]
pub fn Menu(at: PopupAt, children: ChildrenFn) -> impl IntoView {
    let children = StoredValue::new(children);
    view! {
        <Popup at class="menu">
            <div role="menu" on:click=move |_| at.set(None)>{children.with_value(|children| children())}</div>
        </Popup>
    }
}

#[component]
pub fn MenuItem(
    #[prop(into)] label: String,
    #[prop(optional)] glyph: Option<Glyph>,
    /// Shows a check mark.
    #[prop(into, optional)]
    checked: Signal<bool>,
    #[prop(into, optional)] danger: bool,
    #[prop(into, optional)] hint: String,
    #[prop(into)] press: Callback<()>,
) -> impl IntoView {
    view! {
        <button type="button" role="menuitem" class="menu-item" class:danger=danger on:click=move |_| press.run(())>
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
