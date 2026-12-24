use super::Panel;
use crate::widgets::{Glyph, Icon, Keycaps, Menu, MenuItem, PopupAt};
use leptos::{ev, prelude::*};
use model::{document::DocumentKind, search::MOST_HITS};
use wasm_bindgen::JsCast;

/// The kinds that can be searched, in the order of the original's menu.
const KINDS: [DocumentKind; 7] = [
    DocumentKind::Pdf,
    DocumentKind::Markdown,
    DocumentKind::Text,
    DocumentKind::Rtf,
    DocumentKind::Json,
    DocumentKind::Epub,
    DocumentKind::Image,
];

#[component]
pub fn Footer(panel: Panel) -> impl IntoView {
    let count = Memo::new(move |_| panel.hits.with(Vec::len));
    let hint = |key: &str, label: &'static str| {
        view! { <span class="palette-hint"><Keycaps keys=vec![key.to_owned()] />{label}</span> }
    };
    let can_copy =
        Memo::new(move |_| panel.hits.with(|hits| hits.get(panel.selected.get()).is_some_and(|hit| hit.can_copy)));
    let copy = move || {
        let label = move || if panel.copied.get() == Some(panel.selected.get()) { "Copied" } else { "Copy" };
        view! {
            <button type="button" class="palette-hint" on:click=move |_| panel.copy(panel.selected.get_untracked())>
                <Keycaps keys=vec!["Alt Shift C".to_owned()] />
                {label}
            </button>
        }
    };
    let total = move || match count.get() {
        0 => String::new(),
        1 => "1 match".to_owned(),
        MOST_HITS => format!("First {MOST_HITS}"),
        count => format!("{count} matches"),
    };
    view! {
        <Show when=move || { count.get() > 0 }>{hint("↑↓", "Select")}</Show>
        {hint("↩", "Open")}
        <Show when=move || { count.get() > 0 }>{hint("Ctrl ↩", "New Tab")}</Show>
        <Show when=move || can_copy.get()>{copy()}</Show>
        <span class="palette-total">{total}</span>
        <Kinds panel />
    }
}

/// Which files are searched.
#[component]
fn Kinds(panel: Panel) -> impl IntoView {
    let at: PopupAt = RwSignal::new(None);
    let label = |kind: Option<DocumentKind>| kind.map_or("All Files", DocumentKind::search_label);
    let open = move |event: ev::MouseEvent| {
        let button = event.current_target().and_then(|button| button.dyn_into::<web_sys::Element>().ok());
        if let Some(button) = button {
            let place = button.get_bounding_client_rect();
            at.set(Some((place.left(), place.bottom() + 4.0)));
        }
    };
    let item = move |kind: Option<DocumentKind>| {
        view! {
            <MenuItem
                label=label(kind)
                checked=Signal::derive(move || panel.kind.get() == kind)
                press=move |()| panel.kind.set(kind)
            />
        }
    };
    view! {
        <button type="button" class="palette-hint" aria-label="File type" aria-haspopup="menu" on:click=open>
            {move || label(panel.kind.get())}
            <Icon glyph=Glyph::ChevronDown small=true />
        </button>
        <Menu at>{item(None)}{KINDS.map(|kind| item(Some(kind))).collect_view()}</Menu>
    }
}
