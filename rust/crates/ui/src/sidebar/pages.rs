//! The pages of a PDF, to go to and to rearrange.

use crate::{
    browser,
    pdf::Viewer,
    state::Overlay,
    widgets::{Glyph, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    document::DocumentKind,
    pdf::{PageStyle, PdfEdit},
};
use std::sync::Arc;

#[component]
pub fn Pages(viewer: Viewer) -> impl IntoView {
    let document = viewer.document;
    let count = Memo::new(move |_| document.page_count());
    let current = Memo::new(move |_| viewer.view.with(|view| view.page));
    // Several pages can be chosen with Ctrl and Shift, like files.
    let chosen = RwSignal::new(Vec::<usize>::new());
    let dragged = RwSignal::new(None::<usize>);
    let drop_at = RwSignal::new(None::<usize>);
    let menu = PopupAt::new(None);
    Effect::new(move || {
        count.track();
        chosen.set(Vec::new());
    });
    let press = move |page: usize, event: &ev::MouseEvent| {
        if event.ctrl_key() || event.meta_key() {
            chosen.update(|chosen| match chosen.iter().position(|known| *known == page) {
                Some(index) => drop(chosen.remove(index)),
                None => chosen.push(page),
            });
        } else if event.shift_key() {
            let from = chosen.with_untracked(|chosen| chosen.last().copied()).unwrap_or(current.get_untracked());
            chosen.set((from.min(page)..=from.max(page)).collect());
        } else {
            chosen.set(vec![page]);
            viewer.go_to(page);
        }
    };
    let open_menu = move |page: usize, event: ev::MouseEvent| {
        event.prevent_default();
        if untrack(|| document.is_read_only()) {
            return;
        }
        if !chosen.with_untracked(|chosen| chosen.contains(&page)) {
            chosen.set(vec![page]);
        }
        menu.set(Some((f64::from(event.client_x()), f64::from(event.client_y()))));
    };
    let finish_drag = move || {
        if let (Some(from), Some(to)) = (dragged.get_untracked(), drop_at.get_untracked())
            && from != to
        {
            document.edit(PdfEdit::MovePage { from, to });
        }
        dragged.set(None);
        drop_at.set(None);
    };
    view! {
        <ol class="thumbnails" on:drop=move |event| { event.prevent_default(); finish_drag() }>
            <For each=move || 0..count.get() key=|page| *page let(page)>
                <li
                    class="thumbnail"
                    class:current=move || current.get() == page
                    class:chosen=move || chosen.with(|chosen| chosen.len() > 1 && chosen.contains(&page))
                    class:drop-target=move || drop_at.get() == Some(page)
                    draggable="true"
                    on:dragstart=move |event| if !untrack(|| document.is_read_only()) {
                        browser::carry(&event, &format!("Page {}", page + 1));
                        dragged.set(Some(page));
                    }
                    on:dragend=move |_| { dragged.set(None); drop_at.set(None) }
                    on:dragover=move |event| if dragged.get_untracked().is_some() {
                        event.prevent_default();
                        drop_at.set(Some(page));
                    }
                    on:contextmenu=move |event| open_menu(page, event)
                >
                    <button type="button" aria-label=format!("Page {}", page + 1) on:click=move |event| press(page, &event)>
                        <Thumbnail page viewer />
                        <span>{page + 1}</span>
                    </button>
                </li>
            </For>
        </ol>
        <PageMenu viewer menu chosen />
    }
}

#[component]
fn Thumbnail(page: usize, viewer: Viewer) -> impl IntoView {
    const WIDTH: f64 = 116.0;
    let document = viewer.document;
    let size = Memo::new(move |_| document.info.with(|info| info.as_ref()?.pages.get(page).copied()));
    let source = move || {
        let version = document.info.with(|info| info.as_ref().map(|info| info.version.clone()))?;
        let scale = (WIDTH * browser::pixel_ratio() / size.get()?.width * 100.0).ceil() / 100.0;
        Some(document.path.with(|path| document.project.page_url(path, page, scale, false, &version)))
    };
    let height = move || size.get().map(|size| format!("{}px", WIDTH * size.height / size.width));
    view! { <img src=source alt="" loading="lazy" draggable="false" style:width=format!("{WIDTH}px") style:height=height /> }
}

#[component]
fn PageMenu(viewer: Viewer, menu: PopupAt, chosen: RwSignal<Vec<usize>>) -> impl IntoView {
    let document = viewer.document;
    let pages = move || {
        let mut pages = chosen.get_untracked();
        pages.sort_unstable();
        pages
    };
    let rotate = move |degrees: i64| document.edit(PdfEdit::RotatePages { pages: pages(), degrees });
    let after = move || pages().last().map_or(0, |page| page + 1);
    let insert = move |style: PageStyle| document.edit(PdfEdit::InsertPage { at: after(), style });
    let import = move |()| {
        let at = after();
        let chosen = Arc::new(move |source| document.edit(PdfEdit::ImportPages { source, at }));
        // The menu is still closing.
        request_animation_frame(move || viewer.app.show_overlay(Overlay::PickFile { kind: DocumentKind::Pdf, chosen }));
    };
    view! {
        <Menu at=menu>
            <MenuItem label="Turn left" glyph=Glyph::Undo press=move |()| rotate(-90) />
            <MenuItem label="Turn right" glyph=Glyph::Redo press=move |()| rotate(90) />
            <MenuItem label="Duplicate" glyph=Glyph::Copy press=move |()| document.edit(PdfEdit::DuplicatePages { pages: pages() }) />
            <MenuLine />
            <MenuItem label="Insert a blank page" glyph=Glyph::Plus press=move |()| insert(PageStyle::Blank) />
            <MenuItem label="Insert a ruled page" press=move |()| insert(PageStyle::Ruled) />
            <MenuItem label="Insert a squared page" press=move |()| insert(PageStyle::Grid) />
            <MenuItem label="Insert another PDF…" glyph=Glyph::Pages press=import />
            <MenuLine />
            <MenuItem label="Delete" glyph=Glyph::Trash danger=true press=move |()| document.edit(PdfEdit::DeletePages { pages: pages() }) />
        </Menu>
    }
}
