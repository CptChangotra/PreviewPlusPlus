//! The small window for the text of a sticky note (Swift: PDFStickyNoteEditor.swift).
//!
//! Clicking elsewhere keeps what was written, Escape does not.

use super::viewer::Viewer;
use leptos::{ev, html, prelude::*};
use model::pdf::{AnnotationShape, NOTE_SIZE};

/// Its width and about its height, in pixels. They keep it on the page.
const SIZE: (f64, f64) = (290.0, 200.0);

#[component]
pub fn NoteEditor(viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let Some(editing) = viewer.editing.get_untracked() else { return ().into_any() };
    let AnnotationShape::Note { at, text } = editing.draft.shape else { return ().into_any() };
    let known = StoredValue::new(editing.draft.id);
    let words = RwSignal::new(text.clone());
    let field = NodeRef::<html::Textarea>::new();
    Effect::new(move || {
        if let Some(field) = field.get() {
            // The click that opened the note would otherwise take the focus right away again.
            request_animation_frame(move || drop(field.focus()));
        }
    });
    let is_empty = move || words.with(|words| words.trim().is_empty());
    let write = move |event| {
        let text = event_target_value(&event);
        words.set(text.clone());
        viewer.write(text);
    };
    let delete = move |_| {
        viewer.cancel_editing();
        if let Some(id) = known.get_value() {
            viewer.delete(&id);
        }
    };
    let on_key = move |event: ev::KeyboardEvent| {
        match event.key().as_str() {
            "Escape" => viewer.cancel_editing(),
            "Enter" if event.ctrl_key() || event.meta_key() => viewer.finish_editing(true),
            _ => return,
        }
        event.prevent_default();
        event.stop_propagation();
    };
    let place = move || {
        let scale = scale.get();
        let (x, y) = ((at.x + NOTE_SIZE) * scale + 8.0, (at.y + NOTE_SIZE / 2.0) * scale - 40.0);
        let (width, height) = SIZE;
        format!("left: max(0px, min({x}px, 100% - {width}px)); top: max(4px, min({y}px, 100% - {height}px))")
    };
    view! {
        <form
            class="note-editor floating"
            style=place
            style:--note=editing.draft.color.css()
            on:keydown=on_key
            on:submit=move |event| {
                event.prevent_default();
                viewer.finish_editing(true);
            }
        >
            <h3>"Sticky Note"</h3>
            <textarea aria-label="Sticky Note Text" node_ref=field prop:value=text on:input=write></textarea>
            <footer>
                {known.with_value(Option::is_some).then(|| view! {
                    <button type="button" class="danger" on:click=delete>"Delete"</button>
                })}
                <span></span>
                <button type="button" on:click=move |_| viewer.cancel_editing()>"Cancel"</button>
                <button type="submit" class="primary" disabled=is_empty>"Done"</button>
            </footer>
        </form>
    }
    .into_any()
}
