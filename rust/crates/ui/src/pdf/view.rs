//! The pages of a document, with everything that floats above them.

use super::{
    context_menu::{PageContextMenu, PageMenu},
    document::PdfDocument,
    follower::Follower,
    page::PageView,
    page_pill::PagePill,
    redaction::RedactionBar,
    text_box::panel::BoxPanel,
    thumbnails::ThumbnailRail,
    tools::Tool,
    viewer::Viewer,
};
use crate::{
    browser::{self, closest},
    find::FindBar,
    state::{OpenDocument, use_app},
    widgets::{Glyph, Unavailable},
};
use leptos::{ev, prelude::*};
use model::file::file_name;
use uuid::Uuid;

/// Clicks in here belong to whoever is writing on a page, or end the writing themselves.
const NEAR_WRITING: &str = ".pages, .box-panel, .popup, .tools, .backdrop";

#[component]
pub fn PdfView(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let Some(project) = app.project() else { return ().into_any() };
    let path = Memo::new(move |known: Option<&String>| {
        // The pane disappears from the session a moment before this view does.
        app.pane(pane).map(|pane| pane.path).or(known.cloned()).unwrap_or_default()
    });
    let document = PdfDocument::open(app, project, path);
    let viewer = Viewer::new(app, pane, document);
    viewer.listen_to_keys();
    viewer.keep_finding();
    app.register(pane, OpenDocument::Pdf(viewer));
    let finish = move || {
        viewer.finish_ink();
        viewer.finish_editing(false);
        viewer.finish_crop();
    };
    on_cleanup(finish);
    browser::on_leave(move || {
        finish();
        document.is_saving()
    });
    let elsewhere = window_event_listener(ev::pointerdown, move |event| {
        if viewer.editing.with_untracked(Option::is_some) && closest(event.target(), NEAR_WRITING).is_none() {
            viewer.finish_editing(true);
        }
    });
    on_cleanup(move || elsewhere.remove());

    let visible = Memo::new(move |_| {
        let height = viewer.size.get().1;
        viewer.layout.with(|layout| layout.visible(viewer.scroll.get(), height))
    });
    let content_size =
        move || viewer.layout.with(|layout| format!("width: {}px; height: {}px", layout.width, layout.height));
    let on_wheel = move |event: ev::WheelEvent| {
        if event.ctrl_key() || event.meta_key() {
            event.prevent_default();
            // Trackpads report many small steps, mouse wheels a few large ones.
            let by = (-event.delta_y() / 500.0).clamp(-0.2, 0.2);
            viewer.zoom_by(untrack(|| viewer.zoom_factor()) * by);
        }
    };
    let cursor = Memo::new(move |_| viewer.hover.with(|hover| hover.cursor));
    let menu = PageMenu::new();
    view! {
        <div class="pdf">
            <ThumbnailRail viewer />
            <div class="pdf-canvas">
            <FindBar find=viewer.find step=move |by| viewer.step_match(by) />
            {move || document.problem.get().map(|problem| {
                let title = format!("Could Not Open {}", document.path.with(|path| file_name(path).to_owned()));
                view! {
                    <Unavailable glyph=Glyph::Warning title text=problem>
                        <button type="button" on:click=move |_| document.refresh()>"Try Again"</button>
                    </Unavailable>
                }
            })}
            <div
                class="pages"
                class:drawing=move || !matches!(viewer.tool.get(), None | Some(Tool::Markup(_)))
                class:fits=move || viewer.layout.with(|layout| layout.width <= viewer.size.get().0 + 0.5)
                style:cursor=cursor
                tabindex="0"
                node_ref=viewer.container
                on:scroll=move |_| viewer.scrolled()
                on:wheel=on_wheel
                on:pointerdown=move |event| viewer.pointer_down(event)
                on:mousedown=move |event| viewer.mouse_down(event)
                on:pointermove=move |event| viewer.pointer_move(event)
                on:pointerup=move |event| viewer.pointer_up(event)
                on:pointercancel=move |_| { viewer.cancel_gesture(); }
                on:pointerleave=move |_| viewer.pointer_leave()
                on:dblclick=move |event| viewer.double_click(event)
                on:contextmenu=move |event| menu.open(viewer, event)
                on:dragover=move |event| event.prevent_default()
                on:drop=move |event| viewer.drop_files(&event)
            >
                <div class="pages-content" style=content_size>
                    <For each=move || visible.get() key=|index| *index let(index)>
                        <PageView index viewer />
                    </For>
                    <Follower viewer />
                </div>
            </div>
            <PageContextMenu viewer menu />
            <BoxPanel viewer />
            <RedactionBar viewer />
            <Show when=move || !app.is_floating()>
                <PagePill viewer />
            </Show>
            </div>
        </div>
    }
    .into_any()
}
