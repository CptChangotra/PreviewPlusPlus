//! Tabs and their split panes (Swift: splitPanesCanvas in WorkspaceWindowView+Layout.swift).

mod divider;
mod parked;

use crate::{
    book::BookView, browser::use_size, graph::GraphView, notes::NoteView, pdf::PdfView, picture::PictureView,
    state::use_app,
};
use divider::Divider;
use leptos::{html, prelude::*};
use model::{document::DocumentKind, session::fitting_panes};
use parked::ParkedPanes;
use uuid::Uuid;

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
            // They keep their order: the page of a book would load again if its frame moved.
            let mut next: Vec<_> = visited.iter().copied().filter(|id| open.contains(id)).collect();
            next.extend(active.filter(|id| open.contains(id) && !visited.contains(id)));
            next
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
    let container = NodeRef::<html::Div>::new();
    let size = use_size(container);
    let focused =
        move || app.session.with(|session| session.tabs.iter().find(|tab| tab.id == id).map(|tab| tab.focused_pane));
    let shown = Memo::new(move |before: Option<&Vec<Uuid>>| {
        let panes = panes.get();
        let place = |id: Option<&Uuid>| panes.iter().position(|pane| Some(pane) == id);
        let focused = focused();
        // Clicking into a pane that is on screen moves nothing.
        let leading = before.filter(|before| focused.is_some_and(|id| before.contains(&id))).and_then(|b| b.first());
        let fitting = fitting_panes(panes.len(), place(focused.as_ref()).unwrap_or(0), place(leading), size.get().0);
        panes[fitting].to_vec()
    });
    let parked = Signal::derive(move || {
        shown.with(|shown| panes.get().into_iter().filter(|pane| !shown.contains(pane)).collect::<Vec<_>>())
    });
    let has_line = move |id| shown.with(|shown| shown.contains(&id) && shown.last() != Some(&id));
    view! {
        <div class="panes" class:hidden=is_hidden node_ref=container>
            <For each=move || panes.get() key=|id| *id let(id)>
                <PaneFrame id is_split is_parked=Signal::derive(move || !shown.with(|shown| shown.contains(&id))) />
                <Show when=move || has_line(id)>
                    <Divider pane=id shown container />
                </Show>
            </For>
            <ParkedPanes parked />
        </div>
    }
}

#[component]
fn PaneFrame(id: Uuid, is_split: Memo<bool>, is_parked: Signal<bool>) -> impl IntoView {
    let app = use_app();
    let weight = Memo::new(move |_| app.pane(id).map_or(1.0, |pane| pane.weight));
    let title = Memo::new(move |_| app.pane(id).map(|pane| pane.title().to_owned()).unwrap_or_default());
    let focus = move || {
        app.steering.leave_list();
        if !app.session.with_untracked(|session| session.focused().is_some_and(|pane| pane.id == id)) {
            app.session.update(|session| session.focus(id));
        }
    };
    view! {
        <section
            class="pane"
            data-pane=id.to_string()
            class:hidden=is_parked
            class:focused=move || is_split.get() && app.is_focused(id)
            style:flex-grow=move || weight.get().to_string()
            aria-label=title
            on:pointerdown=move |_| focus()
            on:focusin=move |_| focus()
        >
            <Document pane=id />
        </section>
    }
}

/// The view for the kind of document that a pane has open.
#[component]
pub fn Document(pane: Uuid) -> impl IntoView {
    let app = use_app();
    match app.session.with_untracked(|session| session.pane(pane).map(|pane| pane.kind)) {
        None => ().into_any(),
        Some(DocumentKind::Pdf) => view! { <PdfView pane /> }.into_any(),
        Some(DocumentKind::Markdown | DocumentKind::Text | DocumentKind::Rtf | DocumentKind::Json) => {
            view! { <NoteView pane /> }.into_any()
        }
        Some(DocumentKind::Epub) => view! { <BookView pane /> }.into_any(),
        Some(DocumentKind::Image) => view! { <PictureView pane /> }.into_any(),
        Some(DocumentKind::Graph) => view! { <GraphView /> }.into_any(),
    }
}
