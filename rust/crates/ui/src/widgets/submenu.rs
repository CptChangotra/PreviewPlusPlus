use super::{Glyph, Icon};
use leptos::{ev, html, prelude::*};
use std::sync::atomic::{AtomicUsize, Ordering};

/// Which submenu of a menu is open. Only one can be.
#[derive(Clone, Copy)]
struct OpenSubMenu(RwSignal<Option<usize>>);

/// Called by a menu, so that its submenus know of each other.
pub(super) fn provide_submenus() {
    provide_context(OpenSubMenu(RwSignal::new(None)));
}

/// An entry of a menu that opens another menu beside it.
#[component]
pub fn SubMenu(
    #[prop(into)] label: String,
    #[prop(optional)] glyph: Option<Glyph>,
    children: ChildrenFn,
) -> impl IntoView {
    let children = StoredValue::new(children);
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let me = NEXT.fetch_add(1, Ordering::Relaxed);
    let siblings = use_context::<OpenSubMenu>().map_or_else(|| RwSignal::new(None), |OpenSubMenu(open)| open);
    let is_open = Memo::new(move |_| siblings.get() == Some(me));
    let open = move || siblings.set(Some(me));
    let close = move || {
        if siblings.get_untracked() == Some(me) {
            siblings.set(None);
        }
    };
    // For submenus inside this one.
    provide_submenus();
    let panel = NodeRef::<html::Div>::new();
    // How far it has to go up, and whether it has to open to the left, to stay in the window.
    let place = RwSignal::new((0.0, false));
    Effect::new(move || {
        let Some(panel) = panel.get() else { return };
        let limit = |value: Result<wasm_bindgen::JsValue, _>| value.ok().and_then(|v| v.as_f64()).unwrap_or(f64::MAX);
        let bounds = panel.get_bounding_client_rect();
        let too_low = bounds.bottom() - limit(window().inner_height()) + 8.0;
        place.set((too_low.max(0.0), bounds.right() > limit(window().inner_width()) - 8.0));
    });
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "ArrowRight" => open(),
        "ArrowLeft" => close(),
        _ => {}
    };
    view! {
        <div
            class="submenu"
            on:pointerenter=move |event: ev::PointerEvent| if event.pointer_type() == "mouse" { open() }
            on:pointerleave=move |event: ev::PointerEvent| if event.pointer_type() == "mouse" { close() }
            on:keydown=on_key
        >
            <button
                type="button"
                role="menuitem"
                class="menu-item"
                class:open=is_open
                aria-haspopup="menu"
                aria-expanded=move || is_open.get().to_string()
                // The menu around it stays open.
                on:click=move |event| {
                    event.stop_propagation();
                    open();
                }
            >
                <span class="menu-glyph">{glyph.map(|glyph| view! { <Icon glyph=glyph /> })}</span>
                <span class="menu-label">{label}</span>
                <Icon glyph=Glyph::ChevronRight small=true />
            </button>
            <Show when=move || is_open.get()>
                <div
                    class="popup submenu-panel"
                    class:to-the-left=move || place.get().1
                    role="menu"
                    node_ref=panel
                    style:margin-top=move || format!("-{}px", place.get().0)
                >
                    {children.with_value(|children| children())}
                </div>
            </Show>
        </div>
    }
}
