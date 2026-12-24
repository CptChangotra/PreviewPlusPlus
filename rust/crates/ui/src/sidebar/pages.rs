//! The pages of a PDF, to go to and to rearrange (Swift: PDFPagesGridSpaceView.swift).

use super::{SpaceEmpty, SpaceHeader};
use crate::{
    browser,
    commands::{Command, CommandButton},
    pdf::{Thumbnail, Viewer},
    state::{Overlay, use_app},
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{ev, prelude::*};
use model::{
    document::DocumentKind,
    pdf::{PageStyle, PdfEdit, PdfExport},
};
use std::sync::Arc;

#[component]
pub fn Pages() -> impl IntoView {
    let app = use_app();
    move || match app.focused_pdf() {
        Some(viewer) => view! { <PageGrid viewer /> }.into_any(),
        None => view! {
            <SpaceHeader title="PDF Pages" />
            <div class="space-line"></div>
            <SpaceEmpty
                glyph=Glyph::Pages
                title="No Active PDF"
                text="Open a PDF to view pages in a grid and drag-and-drop pages from other PDFs."
            />
        }
        .into_any(),
    }
}

/// Where a page in motion would land.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Drop {
    page: usize,
    is_after: bool,
}

#[component]
fn PageGrid(viewer: Viewer) -> impl IntoView {
    let document = viewer.document;
    let count = Memo::new(move |_| document.page_count());
    let current = Memo::new(move |_| viewer.view.with(|view| view.page));
    // Several pages can be chosen with Ctrl and Shift, like files.
    let chosen = RwSignal::new(Vec::<usize>::new());
    let dragged = RwSignal::new(None::<usize>);
    let drop_at = RwSignal::new(None::<Drop>);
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
    let finish_drag = move |data| {
        if let Some(Drop { page, is_after }) = drop_at.get_untracked() {
            let gap = page + usize::from(is_after);
            match dragged.get_untracked() {
                // Taking the page out moves everything behind it one place forward.
                Some(from) if gap != from && gap != from + 1 => {
                    document.edit(PdfEdit::MovePage { from, to: if gap > from { gap - 1 } else { gap } });
                }
                Some(_) => {}
                None => merge(viewer, data, gap),
            }
        }
        dragged.set(None);
        drop_at.set(None);
    };
    let drag_over = move |page: usize, event: ev::DragEvent| {
        // Pages move within the grid, and PDFs come from elsewhere.
        let has_files = event.data_transfer().is_some_and(|data| data.types().includes(&"Files".into(), 0));
        if dragged.get_untracked().is_none() && (!has_files || untrack(|| document.is_read_only())) {
            return;
        }
        event.prevent_default();
        let card = browser::closest(event.target(), ".page-card").map(|card| card.get_bounding_client_rect());
        let is_after = card.is_some_and(|card| f64::from(event.client_x()) > card.left() + card.width() / 2.0);
        drop_at.set(Some(Drop { page, is_after }));
    };
    let is_drop = move |page: usize, is_after: bool| drop_at.get() == Some(Drop { page, is_after });
    view! {
        <SpaceHeader title="PDF Pages" count=Signal::derive(move || Some(count.get()))>
            <CommandButton command=Command::SlideInPages glyph=Glyph::PagesAdd title="Slide In Pages from PDF" />
        </SpaceHeader>
        <div class="space-line"></div>
        <div class="space-scroll">
            <ol
                class="page-grid"
                on:drop=move |event| {
                    event.prevent_default();
                    event.stop_propagation();
                    finish_drag(event.data_transfer());
                }
                on:dragleave=move |event| if browser::closest(event.related_target(), ".page-grid").is_none() { drop_at.set(None) }
            >
                <For each=move || 0..count.get() key=|page| *page let(page)>
                    <li
                        class="page-card"
                        class:current=move || current.get() == page
                        class:chosen=move || chosen.with(|chosen| chosen.contains(&page))
                        class:dragged=move || dragged.get() == Some(page)
                        class:drop-before=move || is_drop(page, false)
                        class:drop-after=move || is_drop(page, true)
                        draggable="true"
                        on:dragstart=move |event| if !untrack(|| document.is_read_only()) {
                            browser::carry(&event, &format!("Page {}", page + 1));
                            dragged.set(Some(page));
                        }
                        on:dragend=move |_| { dragged.set(None); drop_at.set(None) }
                        on:dragover=move |event| drag_over(page, event)
                        on:contextmenu=move |event| open_menu(page, event)
                    >
                        <button type="button" on:click=move |event| press(page, &event)>
                            <Thumbnail page viewer room=(140.0, 104.0) />
                            <span>{move || document.page_label(page).unwrap_or_else(|| format!("Page {}", page + 1))}</span>
                        </button>
                    </li>
                </For>
            </ol>
            <AppendZone viewer />
        </div>
        <PageMenu viewer menu chosen />
    }
}

/// Takes PDFs from the user's computer. They are copied into the workspace and added at the end.
#[component]
fn AppendZone(viewer: Viewer) -> impl IntoView {
    let is_over = RwSignal::new(false);
    let drop = move |event: ev::DragEvent| {
        event.prevent_default();
        is_over.set(false);
        merge(viewer, event.data_transfer(), untrack(|| viewer.document.page_count()));
    };
    view! {
        <Show when=move || !viewer.document.is_read_only()>
            <div
                class="append-zone"
                class:drop-target=is_over
                on:dragover=move |event| {
                    event.prevent_default();
                    is_over.set(true);
                }
                on:dragleave=move |_| is_over.set(false)
                on:drop=drop
            >
                <Icon glyph=Glyph::PagesAdd />
                "Drop PDF(s) here to copy & merge pages"
            </div>
        </Show>
    }
}

/// Copies PDFs from the user's computer into the workspace and their pages into this one.
fn merge(viewer: Viewer, data: Option<web_sys::DataTransfer>, at: usize) {
    let files = browser::files_of(data.and_then(|data| data.files()));
    let pdfs = files.into_iter().filter(|file| DocumentKind::detect(&file.name()) == Some(DocumentKind::Pdf));
    viewer.app.upload(viewer.app.note_folder(), pdfs.collect(), move |sources| {
        // The last one goes first, so that all of them can go to the same place.
        for source in sources.into_iter().rev() {
            viewer.document.edit(PdfEdit::ImportPages { source, at, pages: Vec::new() });
        }
    });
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
        let chosen = Arc::new(move |source| document.edit(PdfEdit::ImportPages { source, at, pages: Vec::new() }));
        // The menu is still closing.
        request_animation_frame(move || viewer.app.show_overlay(Overlay::PickFile { kind: DocumentKind::Pdf, chosen }));
    };
    // "Rotate Left", or "Rotate 3 Pages Left".
    let label = move |verb: &'static str, one: &'static str, rest: &'static str| {
        Signal::derive(move || match chosen.with(Vec::len) {
            0 | 1 => format!("{verb}{one}{rest}"),
            count => format!("{verb} {count} Pages{rest}"),
        })
    };
    let first = Signal::derive(move || chosen.with(|chosen| chosen.iter().min().copied()).unwrap_or_default());
    view! {
        <Menu at=menu>
            <MenuItem
                label=Signal::derive(move || format!("Go to Page {}", first.get() + 1))
                glyph=Glyph::Forward
                press=move |()| viewer.go_to(first.get_untracked())
            />
            <MenuLine />
            <MenuItem label="Add Blank Page After" glyph=Glyph::Plus press=move |()| insert(PageStyle::Blank) />
            <MenuItem label="Add Ruled Page After" press=move |()| insert(PageStyle::Ruled) />
            <MenuItem label="Add Grid Page After" press=move |()| insert(PageStyle::Grid) />
            <MenuItem label="Insert PDF After…" glyph=Glyph::PagesAdd press=import />
            <MenuLine />
            <MenuItem label=label("Rotate", "", " Left") glyph=Glyph::RotateLeft press=move |()| rotate(-90) />
            <MenuItem label=label("Rotate", "", " Right") glyph=Glyph::RotateRight press=move |()| rotate(90) />
            <MenuItem
                label=label("Duplicate", " Page", "")
                glyph=Glyph::Copy
                press=move |()| document.edit(PdfEdit::DuplicatePages { pages: pages() })
            />
            <MenuItem label=label("Extract", " Page", "…") glyph=Glyph::Document press=move |()| viewer.export(PdfExport::Pages(pages())) />
            <MenuLine />
            <MenuItem
                label=label("Delete", " Page", "")
                glyph=Glyph::Trash
                danger=true
                press=move |()| document.edit(PdfEdit::DeletePages { pages: pages() })
            />
        </Menu>
    }
}
