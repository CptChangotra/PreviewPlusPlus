//! Writing notes and text boxes.

use super::viewer::{Editing, Viewer};
use leptos::{ev, html, prelude::*};
use model::pdf::{AnnotationShape, NOTE_SIZE, TEXT_BOX_LEADING, TEXT_BOX_PADDING};

/// Shows the editor on the page it belongs to.
#[component]
pub fn Editor(index: usize, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    move || {
        let editing = viewer.editing.get().filter(|editing| editing.draft.page == index)?;
        Some(match editing.draft.shape {
            AnnotationShape::Note { .. } => view! { <NoteEditor editing viewer scale /> }.into_any(),
            _ => view! { <TextBoxEditor editing viewer scale /> }.into_any(),
        })
    }
}

/// Escape and clicking elsewhere both save. Nothing written is ever thrown away.
#[component]
fn NoteEditor(editing: Editing, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let field = use_focused_field();
    let text = editing.draft.shape.text().to_owned();
    let AnnotationShape::Note { at, .. } = editing.draft.shape else { return ().into_any() };
    let finish = move || {
        let Some(field) = field.get_untracked() else { return };
        let mut editing = editing.clone();
        editing.draft.shape = AnnotationShape::Note { at, text: field.value() };
        viewer.finish_editing(editing);
    };
    let position = move || format!("left: {}px; top: {}px", at.x * scale.get(), (at.y + NOTE_SIZE + 4.0) * scale.get());
    view! {
        <div class="note-editor floating" style=position>
            <textarea aria-label="Note" placeholder="Write a note" rows="5" node_ref=field prop:value=text on:blur=move |_| finish() on:keydown=leave_on_escape></textarea>
        </div>
    }
    .into_any()
}

/// Looks like the finished text box, so that nothing jumps when it is done.
#[component]
fn TextBoxEditor(editing: Editing, viewer: Viewer, scale: Memo<f64>) -> impl IntoView {
    let field = use_focused_field();
    let text = editing.draft.shape.text().to_owned();
    let color = editing.draft.color.css();
    let AnnotationShape::TextBox { rect, font_size, .. } = editing.draft.shape else { return ().into_any() };
    let finish = move || {
        let Some(field) = field.get_untracked() else { return };
        let mut editing = editing.clone();
        // The box grows with its text.
        let needed = f64::from(field.scroll_height()) / scale.get_untracked();
        let rect = model::pdf::Rect { height: rect.height.max(needed), ..rect };
        editing.draft.shape = AnnotationShape::TextBox { rect, text: field.value(), font_size };
        viewer.finish_editing(editing);
    };
    let style = move || {
        let scale = scale.get();
        format!(
            "left: {}px; top: {}px; width: {}px; min-height: {}px; padding: {}px; font-size: {}px; line-height: {TEXT_BOX_LEADING}; color: {color}",
            rect.x * scale,
            rect.y * scale,
            rect.width * scale,
            rect.height * scale,
            TEXT_BOX_PADDING * scale,
            font_size * scale,
        )
    };
    let grow = move |_| {
        if let Some(field) = field.get_untracked() {
            let _ = field.set_attribute("rows", &(field.value().lines().count().max(1) + 1).to_string());
        }
    };
    view! {
        <textarea class="text-box-editor floating" aria-label="Text box" rows="1" style=style node_ref=field prop:value=text on:input=grow on:blur=move |_| finish() on:keydown=leave_on_escape></textarea>
    }
    .into_any()
}

fn use_focused_field() -> NodeRef<html::Textarea> {
    let field = NodeRef::<html::Textarea>::new();
    Effect::new(move || {
        if let Some(field) = field.get() {
            // The click that opened the editor would otherwise take the focus right away again.
            request_animation_frame(move || drop(field.focus()));
        }
    });
    field
}

fn leave_on_escape(event: ev::KeyboardEvent) {
    if event.key() == "Escape" {
        event.stop_propagation();
        if let Some(field) =
            event.target().and_then(|target| wasm_bindgen::JsCast::dyn_into::<web_sys::HtmlElement>(target).ok())
        {
            let _ = field.blur();
        }
    }
}
