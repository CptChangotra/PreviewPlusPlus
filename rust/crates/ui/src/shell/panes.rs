//! Tabs and their split panes.

use crate::{
    book::BookView,
    graph::GraphView,
    notes::NoteView,
    pdf::PdfView,
    picture::PictureView,
    state::use_app,
    widgets::{Glyph, IconButton},
};
use leptos::{ev, html, prelude::*};
use model::document::DocumentKind;
use uuid::Uuid;
use wasm_bindgen::JsCast;

/// Every tab that has been looked at stays alive but hidden, so that going back to it is
/// instant and keeps its scroll position and the browser's undo history.
#[component]
pub fn Tabs() -> impl IntoView {
    let app = use_app();
    let visited = RwSignal::new(Vec::<Uuid>::new());
    Effect::new(move || {
        let (open, active) =
            app.session.with(|session| (session.tabs.iter().map(|tab| tab.id).collect::<Vec<_>>(), session.active_tab));
        let next: Vec<Uuid> = visited.with_untracked(|visited| {
            let known = visited.iter().copied().filter(|id| open.contains(id) && Some(*id) != active);
            known.chain(active.filter(|id| open.contains(id))).collect()
        });
        if visited.with_untracked(|visited| *visited != next) {
            visited.set(next);
        }
    });
    view! {
        <For each=move || visited.get() key=|id| *id let(id)>
            <TabContent id />
        </For>
    }
}

#[component]
fn TabContent(id: Uuid) -> impl IntoView {
    let app = use_app();
    let panes = Memo::new(move |_| {
        app.session.with(|session| {
            let tab = session.tabs.iter().find(|tab| tab.id == id);
            tab.map(|tab| tab.panes.iter().map(|pane| pane.id).collect::<Vec<_>>()).unwrap_or_default()
        })
    });
    let is_hidden = Memo::new(move |_| app.session.with(|session| session.active_tab != Some(id)));
    let is_split = Memo::new(move |_| panes.with(|panes| panes.len() > 1));
    let last = Memo::new(move |_| panes.with(|panes| panes.last().copied()));
    let container = NodeRef::<html::Div>::new();
    view! {
        <div class="panes" class:hidden=is_hidden node_ref=container>
            <For each=move || panes.get() key=|id| *id let(id)>
                <PaneFrame id is_split />
                <Show when=move || last.get() != Some(id)>
                    <Divider pane=id container />
                </Show>
            </For>
        </div>
    }
}

#[component]
fn PaneFrame(id: Uuid, is_split: Memo<bool>) -> impl IntoView {
    let app = use_app();
    let weight = Memo::new(move |_| app.pane(id).map_or(1.0, |pane| pane.weight));
    let title = Memo::new(move |_| app.pane(id).map(|pane| pane.title().to_owned()).unwrap_or_default());
    let Some(pane) = app.session.with_untracked(|session| session.pane(id).cloned()) else {
        return ().into_any();
    };
    let content = match pane.kind {
        DocumentKind::Pdf => view! { <PdfView pane=id /> }.into_any(),
        DocumentKind::Markdown | DocumentKind::Text | DocumentKind::Json => view! { <NoteView pane=id /> }.into_any(),
        DocumentKind::Epub => view! { <BookView pane=id /> }.into_any(),
        DocumentKind::Image => view! { <PictureView pane=id /> }.into_any(),
        DocumentKind::Graph => view! { <GraphView /> }.into_any(),
    };
    let focus = move || {
        if !app.session.with_untracked(|session| session.focused().is_some_and(|pane| pane.id == id)) {
            app.session.update(|session| session.focus(id));
        }
    };
    view! {
        <section
            class="pane"
            class:focused=move || is_split.get() && app.is_focused(id)
            style:flex-grow=move || weight.get().to_string()
            aria-label=title
            on:pointerdown=move |_| focus()
            on:focusin=move |_| focus()
        >
            <Show when=move || is_split.get()>
                <div class="pane-bar">
                    <span class="pane-title">{title}</span>
                    <IconButton glyph=Glyph::Arrow label="Move to its own tab" press=move |_| app.session.update(|session| session.separate(id)) />
                    <IconButton glyph=Glyph::Close label="Close pane" press=move |_| app.session.update(|session| session.close_pane(id)) />
                </div>
            </Show>
            {content}
        </section>
    }
    .into_any()
}

/// Drag it, or focus it and use the arrow keys.
#[component]
fn Divider(pane: Uuid, container: NodeRef<html::Div>) -> impl IntoView {
    let app = use_app();
    let last_x = RwSignal::new(None::<f64>);
    let resize = move |by: f64| app.session.update(|session| session.resize(pane, by));
    let start = move |event: ev::PointerEvent| {
        if let Some(target) = event.current_target() {
            let _ = target.unchecked_into::<web_sys::Element>().set_pointer_capture(event.pointer_id());
        }
        last_x.set(Some(f64::from(event.client_x())));
    };
    let drag = move |event: ev::PointerEvent| {
        let (Some(last), Some(container)) = (last_x.get_untracked(), container.get_untracked()) else { return };
        let x = f64::from(event.client_x());
        resize((x - last) / f64::from(container.client_width()).max(1.0));
        last_x.set(Some(x));
    };
    let on_key = move |event: ev::KeyboardEvent| match event.key().as_str() {
        "ArrowLeft" => resize(-0.02),
        "ArrowRight" => resize(0.02),
        _ => {}
    };
    view! {
        <div
            class="divider"
            role="separator"
            aria-orientation="vertical"
            aria-label="Resize panes"
            tabindex="0"
            on:pointerdown=start
            on:pointermove=drag
            on:pointerup=move |_| last_x.set(None)
            on:pointercancel=move |_| last_x.set(None)
            on:keydown=on_key
        ></div>
    }
}
