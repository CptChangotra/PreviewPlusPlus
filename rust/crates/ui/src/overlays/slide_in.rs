//! Takes pages out of another PDF (Swift: SlideInPagesSheet in Sheets.swift).

use crate::{
    api::Project,
    browser,
    state::{Answer, App, use_app},
    widgets::{Dialog, Glyph, Icon},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    document::DocumentKind,
    file::{FileNode, file_name},
    pdf::PdfInfo,
};
use std::collections::BTreeSet;

#[derive(Clone, PartialEq)]
struct Source {
    path: String,
    info: PdfInfo,
}

#[component]
pub fn SlideIn(done: Answer<(String, Vec<usize>, bool)>) -> impl IntoView {
    let app = use_app();
    let source = RwSignal::new(None::<Source>);
    let chosen = RwSignal::new(BTreeSet::<usize>::new());
    let is_next = RwSignal::new(true);
    let open = move |path: String| load(app, path, source, chosen);
    let from_computer = move |_| {
        browser::choose_files(".pdf", move |files| {
            app.upload(app.note_folder(), files, move |paths| paths.into_iter().take(1).for_each(open));
        });
    };
    let known = app.tree.with_untracked(|tree| {
        let files = tree.iter().flat_map(FileNode::files).filter(|file| file.kind() == Some(DocumentKind::Pdf));
        files.map(|file| file.path.clone()).collect::<Vec<_>>()
    });
    let count = move || chosen.with(BTreeSet::len);
    let submit = move |_| {
        let Some(source) = source.get_untracked() else { return };
        app.close_overlay();
        done((source.path, chosen.get_untracked().into_iter().collect(), is_next.get_untracked()));
    };
    let select_all = move |_| {
        let pages = source.with_untracked(|source| source.as_ref().map_or(0, |source| source.info.pages.len()));
        chosen.set((0..pages).collect());
    };
    view! {
        <Dialog label="Slide In Pages from Another PDF" class="slide-in" close=move |()| app.close_overlay()>
            <h2>"Slide In Pages from Another PDF"</h2>
            <div class="slide-in-source">
                <select aria-label="PDF of this workspace" on:change=move |event| open(event_target_value(&event))>
                    <option value="" disabled selected=move || source.with(Option::is_none)>"Choose from this workspace…"</option>
                    {known.into_iter().map(|path| {
                        let value = path.clone();
                        let is_open = move || source.with(|source| source.as_ref().is_some_and(|source| source.path == value));
                        view! { <option value=path.clone() selected=is_open>{path.clone()}</option> }
                    }).collect_view()}
                </select>
                <button type="button" on:click=from_computer>"Choose PDF…"</button>
            </div>
            {move || match source.get() {
                None => view! {
                    <div class="space-empty">
                        <Icon glyph=Glyph::PagesAdd />
                        <p>"Pick a source PDF to preview and slide selected pages into the active document."</p>
                    </div>
                }.into_any(),
                Some(source) => view! {
                    <div class="slide-in-bar">
                        <span>{format!("{} — {} pages", file_name(&source.path), source.info.pages.len())}</span>
                        <button type="button" on:click=select_all>"Select All"</button>
                        <button type="button" on:click=move |_| chosen.set(BTreeSet::new())>"Clear"</button>
                    </div>
                    <PageTiles source chosen />
                }.into_any(),
            }}
            <label class="setting">
                <input type="checkbox" prop:checked=is_next on:change=move |event| is_next.set(event_target_checked(&event)) />
                <span>"Insert right after current page"</span>
            </label>
            <div class="dialog-buttons">
                <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                <button type="button" class="primary" disabled=move || count() == 0 on:click=submit>
                    {move || match count() {
                        1 => "Slide In 1 Page".to_owned(),
                        count => format!("Slide In {count} Pages"),
                    }}
                </button>
            </div>
        </Dialog>
    }
}

/// Opens a PDF with all of its pages chosen.
fn load(app: App, path: String, source: RwSignal<Option<Source>>, chosen: RwSignal<BTreeSet<usize>>) {
    let Some(project) = app.project() else { return };
    spawn_local(async move {
        match project.pdf_info(&path).await {
            Ok(info) => {
                chosen.set((0..info.pages.len()).collect());
                source.set(Some(Source { path, info }));
            }
            Err(error) => app.report(error),
        }
    });
}

#[component]
fn PageTiles(source: Source, chosen: RwSignal<BTreeSet<usize>>) -> impl IntoView {
    /// The height of a tile, as in `35-dialogs.css`.
    const HEIGHT: f64 = 115.0;
    let app = use_app();
    let project: Option<Project> = app.project();
    let tile = move |(page, size): (usize, &model::pdf::PageSize)| {
        let scale = HEIGHT * browser::pixel_ratio() / size.height;
        let address =
            project.map(|project| project.page_url(&source.path, page, scale, false, &source.info.version, &[]));
        let is_chosen = move || chosen.with(|chosen| chosen.contains(&page));
        let toggle = move |_| {
            chosen.update(|chosen| {
                if !chosen.remove(&page) {
                    chosen.insert(page);
                }
            });
        };
        view! {
            <button type="button" class="page-tile" class:active=is_chosen aria-pressed=move || is_chosen().to_string() on:click=toggle>
                <img src=address alt="" loading="lazy" />
                <span>{format!("Page {}", page + 1)}</span>
                <Show when=is_chosen><Icon glyph=Glyph::CheckCircle /></Show>
            </button>
        }
    };
    view! { <div class="page-tiles">{source.info.pages.iter().enumerate().map(tile).collect_view()}</div> }
}
