//! Small pictures of the pages, and the rail that shows them beside the document
//! (Swift: `pdfThumbnailRail` in WorkspaceWindowView+Documents.swift).

use super::viewer::Viewer;
use crate::browser;
use leptos::{html, prelude::*};
use web_sys::{ScrollIntoViewOptions, ScrollLogicalPosition};

/// A page as large as `room` allows. The style sheets decide which side counts.
#[component]
pub fn Thumbnail(page: usize, viewer: Viewer, room: (f64, f64)) -> impl IntoView {
    let document = viewer.document;
    let size = Memo::new(move |_| document.info.with(|info| info.as_ref()?.pages.get(page).copied()));
    let source = move || {
        let version = document.info.with(|info| info.as_ref().map(|info| info.version.clone()))?;
        let size = size.get()?;
        let scale = (room.0 / size.width).min(room.1 / size.height) * browser::pixel_ratio();
        let scale = (scale * 100.0).ceil() / 100.0;
        let is_dark = viewer.has_dark_pages();
        Some(document.path.with(|path| document.project.page_url(path, page, scale, is_dark, &version, &[])))
    };
    // Known before the picture arrives, so that nothing moves.
    let shape = move || size.get().map(|size| format!("aspect-ratio: {} / {}", size.width, size.height));
    view! { <img src=source alt="" loading="lazy" draggable="false" style=shape /> }
}

#[component]
pub fn ThumbnailRail(viewer: Viewer) -> impl IntoView {
    let app = viewer.app;
    let is_shown = Memo::new(move |_| {
        app.shows_thumbnails() && !app.is_floating() && app.is_focused(viewer.pane) && viewer.document.page_count() > 0
    });
    view! {
        <Show when=move || is_shown.get()>
            <Rail viewer />
        </Show>
    }
}

#[component]
fn Rail(viewer: Viewer) -> impl IntoView {
    let count = Memo::new(move |_| viewer.document.page_count());
    let current = Memo::new(move |_| viewer.view.with(|view| view.page));
    let list = NodeRef::<html::Nav>::new();
    let row = move |page: usize| {
        let label = Memo::new(move |_| viewer.document.page_label(page).unwrap_or_else(|| (page + 1).to_string()));
        let is_current = move || current.get() == page;
        view! {
            <button
                type="button"
                aria-label=move || format!("Page {}", label.get())
                aria-current=move || is_current().then_some("page")
                on:click=move |_| viewer.go_to(page)
            >
                <Thumbnail page viewer room=(82.0, 126.0) />
                <span>{label}</span>
            </button>
        }
    };
    // A long document opens in the middle, and so does its rail.
    Effect::new(move || {
        let (Some(list), page) = (list.get(), untrack(|| current.get())) else { return };
        if let Some(row) = list.children().item(page as u32) {
            let how = ScrollIntoViewOptions::new();
            how.set_block(ScrollLogicalPosition::Center);
            row.scroll_into_view_with_scroll_into_view_options(&how);
        }
    });
    view! {
        <nav class="thumbnail-rail" aria-label="Pages" node_ref=list>
            <For each=move || 0..count.get() key=|page| *page children=row />
        </nav>
    }
}
