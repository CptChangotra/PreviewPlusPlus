//! The annotations of a PDF as a list.

use super::OpenDocument;
use crate::pdf::Viewer;
use leptos::prelude::*;
use model::pdf::Annotation;

#[component]
pub fn Annotations(document: Signal<Option<OpenDocument>>) -> impl IntoView {
    move || match document.get() {
        Some(OpenDocument::Pdf(viewer)) => Some(view! { <AnnotationList viewer /> }),
        _ => None,
    }
}

#[component]
fn AnnotationList(viewer: Viewer) -> impl IntoView {
    // In reading order rather than in the order they were made.
    let sorted = Memo::new(move |_| {
        let mut annotations = viewer.document.annotations.get();
        annotations.sort_by(|a, b| a.page.cmp(&b.page).then(a.bounds.y.total_cmp(&b.bounds.y)));
        annotations
    });
    view! {
        <ul class="annotation-list">
            {move || sorted.get().into_iter().map(|annotation| view! { <AnnotationItem annotation viewer /> }).collect_view()}
        </ul>
        <Show when=move || sorted.with(Vec::is_empty)>
            <p class="panel-hint">"Select text and choose a colour to highlight it. Everything you mark is listed here."</p>
        </Show>
    }
}

#[component]
fn AnnotationItem(annotation: Annotation, viewer: Viewer) -> impl IntoView {
    let id = StoredValue::new(annotation.id);
    let (page, y) = (annotation.page, annotation.bounds.y);
    let text = annotation.shape.text().to_owned();
    let label = annotation.shape.label().to_owned();
    let go = move |_| {
        viewer.reveal(page, y);
        viewer.selected.set(Some(id.get_value()));
    };
    view! {
        <li>
            <button type="button" class:current=move || viewer.selected.with(|selected| *selected == Some(id.get_value())) on:click=go>
                <span class="annotation-mark" style:background=annotation.color.css()></span>
                <span class="annotation-text">{if text.is_empty() { label } else { text }}</span>
                <span class="annotation-page">{page + 1}</span>
            </button>
        </li>
    }
}
