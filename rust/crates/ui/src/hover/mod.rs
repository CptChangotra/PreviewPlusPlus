//! What appears beside a file or a link below the pointer: its full name after a moment, or with
//! Ctrl held down what is in it.
//!
//! Swift: FileHoverPreview.swift

mod content;
mod zone;

use crate::{
    browser::{Debounce, closest},
    state::{App, OpenDocument, use_app},
};
use content::Content;
use leptos::{ev, html, portal::Portal, prelude::*};
use model::file::file_name;
use web_sys::{EventTarget, HtmlElement};
use zone::{Area, Zone};

/// How long the pointer rests before a name appears.
const NAME_DELAY: u64 = 700;
/// Between the file and its card, where the arrow is.
const GAP: f64 = 12.0;
const EDGE: f64 = 8.0;

/// What the pointer is on.
#[derive(Clone, PartialEq)]
struct Spot {
    path: String,
    area: Area,
    /// Links have their name in the text already.
    is_row: bool,
}

#[derive(Clone, PartialEq)]
struct Shown {
    spot: Spot,
    /// What is in the file, or else only its name.
    is_preview: bool,
}

/// The last thing the pointer did.
#[derive(Clone, Copy, Default)]
struct Pointer {
    at: (f64, f64),
    has_entered: bool,
}

#[component]
pub fn HoverCards() -> impl IntoView {
    let app = use_app();
    let shown = RwSignal::new(None::<Shown>);
    let card = NodeRef::<html::Div>::new();
    let pointer = StoredValue::new(Pointer::default());
    let waiting = StoredValue::new(None::<Spot>);
    let name_delay = Debounce::new(NAME_DELAY);
    let hide = move || {
        name_delay.cancel();
        waiting.set_value(None);
        if shown.with_untracked(Option::is_some) {
            shown.set(None);
        }
    };
    let look = move |target: Option<EventTarget>, at: (f64, f64), has_ctrl: bool| {
        pointer.update_value(|pointer| pointer.at = at);
        if let Some(now) = shown.get_untracked().filter(|now| now.is_preview) {
            let preview = card.get_untracked().map_or(Area::default(), |card| Area::of(&card));
            let zone = Zone::of(at, now.spot.area, preview);
            pointer.update_value(|pointer| pointer.has_entered |= zone == Zone::OnCard);
            if zone.keeps_open(has_ctrl, pointer.with_value(|pointer| pointer.has_entered)) {
                return;
            }
        }
        let Some(spot) = spot_at(app, target, at) else { return hide() };
        if has_ctrl {
            name_delay.cancel();
            waiting.set_value(None);
            pointer.update_value(|pointer| pointer.has_entered = false);
            shown.set(Some(Shown { spot, is_preview: true }));
            return;
        }
        if !spot.is_row {
            return hide();
        }
        if waiting.with_value(|waiting| waiting.as_ref() == Some(&spot)) {
            return;
        }
        hide();
        waiting.set_value(Some(spot.clone()));
        name_delay.run(move || shown.set(Some(Shown { spot, is_preview: false })));
    };
    let under_pointer = move || {
        let at = pointer.with_value(|pointer| pointer.at);
        (document().element_from_point(at.0 as f32, at.1 as f32).map(Into::into), at)
    };
    let handles = [
        window_event_listener(ev::pointermove, move |event| {
            // A finger does not hover, and what is dragged covers the files.
            if event.pointer_type() == "mouse" && event.buttons() == 0 {
                let has_ctrl = event.ctrl_key() || event.meta_key();
                look(event.target(), (event.client_x().into(), event.client_y().into()), has_ctrl);
            }
        }),
        window_event_listener(ev::keydown, move |event| match event.key().as_str() {
            "Control" | "Meta" if !event.repeat() => {
                let (target, at) = under_pointer();
                look(target, at, true);
            }
            "Escape" => hide(),
            _ => {}
        }),
        window_event_listener(ev::keyup, move |event| {
            if matches!(event.key().as_str(), "Control" | "Meta") {
                let (target, at) = under_pointer();
                look(target, at, false);
            }
        }),
        window_event_listener(ev::pointerdown, move |event| {
            if closest(event.target(), ".hover-card").is_none() {
                hide();
            }
        }),
        window_event_listener(ev::blur, move |_| {
            // A book in the card takes the focus when it is clicked.
            if card.get_untracked().is_none_or(|card| !card.contains(document().active_element().as_deref())) {
                hide();
            }
        }),
    ];
    on_cleanup(move || handles.into_iter().for_each(WindowListenerHandle::remove));
    move || shown.get().map(|shown| view! { <Portal><Card shown=shown.clone() card /></Portal> })
}

#[component]
fn Card(shown: Shown, card: NodeRef<html::Div>) -> impl IntoView {
    let Shown { spot, is_preview } = shown;
    let place = RwSignal::new(None::<(f64, f64, f64, bool)>);
    // It goes beside the file, on the side with more room, and then up or down into the window.
    Effect::new(move || {
        let Some(card) = card.get() else { return };
        let (width, height) = (f64::from(card.offset_width()), f64::from(card.offset_height()));
        let limit = |value: Result<wasm_bindgen::JsValue, _>| value.ok().and_then(|v| v.as_f64()).unwrap_or(f64::MAX);
        let (right, bottom) = (limit(window().inner_width()) - EDGE, limit(window().inner_height()) - EDGE);
        let is_left = spot.area.right + GAP + width > right && spot.area.left - GAP - width > EDGE;
        let x = if is_left { spot.area.left - GAP - width } else { spot.area.right + GAP };
        let middle = f64::midpoint(spot.area.top, spot.area.bottom);
        let y = (middle - height / 2.0).min(bottom - height).max(EDGE);
        place.set(Some((x.min(right - width).max(EDGE), y, middle - y, is_left)));
    });
    let left = move || place.get().map(|(x, ..)| format!("{x}px"));
    let top = move || place.get().map(|(_, y, ..)| format!("{y}px"));
    let arrow = move || place.get().map(|(_, _, arrow, _)| format!("{arrow}px"));
    view! {
        <div
            class="hover-card"
            class:preview=is_preview
            class:at-the-left=move || place.get().is_some_and(|(.., is_left)| is_left)
            class:placed=move || place.with(Option::is_some)
            node_ref=card
            style:left=left
            style:top=top
            style:--arrow=arrow
        >
            {if is_preview {
                view! { <Content path=spot.path.clone() /> }.into_any()
            } else {
                view! { <p>{file_name(&spot.path).to_owned()}</p> }.into_any()
            }}
        </div>
    }
}

/// The file that a row or link below the pointer stands for.
fn spot_at(app: App, target: Option<EventTarget>, at: (f64, f64)) -> Option<Spot> {
    if let Some(row) = closest(target.clone(), "[data-file]") {
        return Some(Spot { path: row.get_attribute("data-file")?, area: Area::of(&row), is_row: true });
    }
    // Links as the server renders them, then those in an editor.
    let link: HtmlElement = closest(target, "a[data-path], .editor .link")?;
    let path = link.get_attribute("data-path").or_else(|| {
        let editor = app.shown_documents().into_iter().find_map(|document| match document {
            OpenDocument::Note(editor) if editor.contains(&link) => Some(editor),
            _ => None,
        });
        editor?.file_behind_link(at)
    });
    Some(Spot { path: path?, area: Area::of(&link), is_row: false })
}
