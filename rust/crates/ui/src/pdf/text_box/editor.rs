//! Writing in a text box (Swift: TextBoxEditorView.swift).
//!
//! It looks like the finished box, so that nothing jumps when the writing is done.

use super::{measure::letter_at, view::position};
use crate::pdf::viewer::Viewer;
use leptos::{ev, html, prelude::*};
use model::pdf::{AnnotationShape, TextBoxStyle};

/// What a new box says until something is written.
const FIRST_WORDS: &str = "Text";

#[component]
pub fn BoxEditor(viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let field = NodeRef::<html::Textarea>::new();
    let start = viewer.editing.get_untracked();
    let written = start.as_ref().map(|editing| editing.draft.shape.text().to_owned()).unwrap_or_default();
    let is_new = start.as_ref().is_some_and(|editing| editing.before.is_none());
    let first = if is_new && written.is_empty() { FIRST_WORDS.to_owned() } else { written };
    let style = Memo::new(move |known: Option<&TextBoxStyle>| {
        let now = viewer.editing.with(|editing| match editing.as_ref().map(|editing| &editing.draft.shape) {
            Some(AnnotationShape::TextBox { style, .. }) => Some(style.clone()),
            _ => None,
        });
        // The editor disappears a moment after what it edits.
        now.or_else(|| known.cloned()).unwrap_or_default()
    });
    let rect = Memo::new(move |known: Option<&_>| {
        viewer.edited_box().map(|(_, rect)| rect).or_else(|| known.copied()).unwrap_or_default()
    });
    let words = {
        let first = first.clone();
        Memo::new(move |_| {
            let written = viewer.editing.with(|editing| editing.as_ref().map(|e| e.draft.shape.text().to_owned()));
            written.filter(|text| !text.is_empty()).unwrap_or_else(|| first.clone())
        })
    };
    let width = Memo::new(move |_| rect.get().width);
    // The box grows with its words, which are another size once their font has arrived.
    Effect::new(move |measured: Option<bool>| {
        viewer.app.fonts.track();
        let needed = viewer.needed_height(&style.get(), &words.get(), width.get());
        viewer.editing.update(|editing| {
            if let Some(editing) = editing {
                editing.needed.0 = needed;
                if measured.is_none() {
                    editing.needed.1 = needed;
                }
            }
        });
        true
    });
    let caret = start.and_then(|editing| editing.caret);
    Effect::new(move || {
        let Some(field) = field.get() else { return };
        // The click that opened the editor would otherwise take the focus right away again.
        request_animation_frame(move || {
            let _ = field.focus();
            let text = field.value();
            let at = caret.and_then(|caret| {
                let (scale, rect) = (scale.get_untracked(), rect.get_untracked());
                let outer = field.parent_element()?;
                let bounds = outer.get_bounding_client_rect();
                let point = (bounds.left() + (caret.x - rect.x) * scale, bounds.top() + (caret.y - rect.y) * scale);
                let css = format!("{} inset: 0; z-index: 9;", untrack(|| viewer.text_css(&style.get(), scale)));
                letter_at(&outer, &text, &css, point)
            });
            match at {
                Some(at) => drop(field.set_selection_range(at as u32, at as u32)),
                None => field.select(),
            }
        });
    });
    let on_key = move |event: ev::KeyboardEvent| {
        match (event.key().as_str(), event.alt_key()) {
            ("Escape", _) => viewer.step_back(),
            ("ArrowUp", true) => drop(viewer.step_color(-1)),
            ("ArrowDown", true) => drop(viewer.step_color(1)),
            _ => return,
        }
        event.prevent_default();
        event.stop_propagation();
    };
    let fill = move || style.with(|style| style.fill.map(|fill| viewer.shown(fill)));
    view! {
        <div class="text-box edited" style=move || position(rect.get(), scale.get()) style:background-color=fill>
            <textarea
                aria-label="PDF text box"
                spellcheck="true"
                node_ref=field
                prop:value=first
                style=move || style.with(|style| viewer.text_css(style, scale.get()))
                style:caret-color=move || style.with(|style| viewer.shown(style.color))
                on:input=move |event| viewer.write(event_target_value(&event))
                on:keydown=on_key
            ></textarea>
        </div>
    }
}
