use super::{Glyph, Icon};
use leptos::{context::Provider, ev, html, prelude::*};
use std::sync::atomic::{AtomicUsize, Ordering};

/// Which submenu of a menu is open. Only one can be.
#[derive(Clone, Copy)]
struct OpenSubMenu(RwSignal<Option<usize>>);

/// What is in one menu. Its submenus know of each other, but of none in another menu.
///
/// `provide_context` alone does not do: whatever is next to this menu would find it too, and so would this menu when
/// it opens again. By then the signal is gone, and reading it crashes the interface.
#[component]
pub(super) fn Entries(children: ChildrenFn) -> impl IntoView {
    view! { <Provider value=OpenSubMenu(RwSignal::new(None))>{children()}</Provider> }
}

/// An entry of a menu that opens another menu beside it.
#[component]
pub fn SubMenu(
    #[prop(into)] label: String,
    #[prop(optional)] glyph: Option<Glyph>,
    children: ChildrenFn,
) -> impl IntoView {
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
                <Panel children=children.clone() />
            </Show>
        </div>
    }
}

/// The menu beside the entry. It is made anew each time, so it is measured where it opens by itself.
#[component]
fn Panel(children: ChildrenFn) -> impl IntoView {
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
    view! {
        <div
            class="popup submenu-panel"
            class:to-the-left=move || place.get().1
            role="menu"
            node_ref=panel
            style:margin-top=move || format!("-{}px", place.get().0)
        >
            <Entries children />
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    #[test]
    fn a_menu_opens_again_without_what_it_knew_before() {
        let around = Owner::new();
        for _ in 0..3 {
            // What the framework does each time a menu opens.
            around.with_cleanup(|| {
                assert!(use_context::<OpenSubMenu>().is_none());
                let found = Arc::new(Mutex::new(None));
                let inside = found.clone();
                let entries = move || *inside.lock().unwrap() = use_context::<OpenSubMenu>();
                let _menu = view! { <Entries children=ToChildren::to_children(entries) /> };
                let OpenSubMenu(open) = found.lock().unwrap().expect("the entries know of each other");
                assert_eq!(open.try_get_untracked(), Some(None));
                open.set(Some(1));
                assert!(use_context::<OpenSubMenu>().is_none(), "what is beside the menu knows nothing of it");
            });
        }
    }
}
