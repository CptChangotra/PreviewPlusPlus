//! The tab switcher (Swift: TabSwitcherOverlayView.swift).

mod preview;

use super::palette::show_nearest;
use crate::{
    state::{App, OpenDocument, use_app},
    widgets::{Glyph, Icon},
};
use leptos::{html, prelude::*};
use model::{
    file::{file_name, parent_of},
    session::Pane,
};
use preview::Preview;

const HINTS: [(&str, &str); 5] = [
    ("Ctrl+Tab", "Next"),
    ("Ctrl+Shift+Tab", "Previous"),
    ("Release Ctrl", "Open"),
    ("W", "Close Tab"),
    ("S", "Split"),
];

#[component]
pub fn TabSwitcher() -> impl IntoView {
    let app = use_app();
    let is_open = Memo::new(move |_| app.switcher.get().is_some());
    view! {
        <Show when=move || is_open.get()>
            <SwitcherPanel />
        </Show>
    }
}

#[component]
fn SwitcherPanel() -> impl IntoView {
    let app = use_app();
    let list = NodeRef::<html::Ul>::new();
    let panes = Memo::new(move |_| app.panes_by_use());
    let selected = Memo::new(move |_| {
        let id = app.switcher.get()?.selected;
        panes.with(|panes| panes.iter().find(|(_, pane)| pane.id == id).map(|(_, pane)| pane.clone()))
    });
    Effect::new(move || {
        let id = selected.with(|pane| pane.as_ref().map(|pane| pane.id));
        if let Some(index) = panes.with(|panes| panes.iter().position(|(_, pane)| Some(pane.id) == id)) {
            show_nearest(list, index);
        }
    });
    let rows = move || {
        let is_split =
            |tab| app.session.with_untracked(|session| session.tabs.iter().any(|t| t.id == tab && t.is_split()));
        let row = |(tab, pane)| view! { <Row pane is_split=is_split(tab) selected /> };
        panes.get().into_iter().map(row).collect_view()
    };
    view! {
        <div class="backdrop switcher-backdrop" on:mousedown=move |_| app.switcher.set(None)>
            <div class="dialog palette switcher" role="dialog" aria-label="Open documents" on:mousedown=|event| event.stop_propagation()>
                <div class="switcher-columns">
                    <ul class="switcher-list" role="listbox" node_ref=list>{rows}</ul>
                    <section class="switcher-preview">{move || selected.get().map(|pane| view! { <Preview pane /> })}</section>
                </div>
                <footer class="palette-foot">
                    {HINTS.map(|(keys, label)| view! { <Hint keys label /> }).collect_view()}
                    <span class="space"></span>
                    <Hint keys="Esc" label="Cancel" />
                </footer>
            </div>
        </div>
    }
}

#[component]
fn Hint(keys: &'static str, label: &'static str) -> impl IntoView {
    view! { <span class="palette-hint"><kbd class="key">{keys}</kbd>{label}</span> }
}

#[component]
fn Row(pane: Pane, is_split: bool, selected: Memo<Option<Pane>>) -> impl IntoView {
    let app = use_app();
    let id = pane.id;
    let is_selected = Memo::new(move |_| selected.with(|pane| pane.as_ref().is_some_and(|pane| pane.id == id)));
    let is_active = untrack(|| app.focused_pane()) == Some(id);
    let open = move |_| {
        app.switcher.set(None);
        app.session.update(|session| session.show(id));
    };
    view! {
        <li
            role="option"
            class="switcher-row"
            class:selected=is_selected
            class:active=is_active
            aria-selected=move || is_selected.get().to_string()
            on:click=open
        >
            <Icon glyph=Glyph::for_kind(pane.kind) />
            <span class="choice-text">
                <strong>
                    {pane.title().to_owned()}
                    {is_unsaved(app, id).then(|| view! { <span class="dirty-dot" title="Not saved yet"></span> })}
                </strong>
                <small>{folder_of(app, &pane)}</small>
            </span>
            {is_split.then(|| view! { <span title="Part of a split group"><Icon glyph=Glyph::Split /></span> })}
            {is_active.then(|| view! { <span title="Active tab"><Icon glyph=Glyph::Check /></span> })}
        </li>
    }
}

fn is_unsaved(app: App, pane: uuid::Uuid) -> bool {
    untrack(|| match app.document(pane) {
        Some(OpenDocument::Pdf(viewer)) => viewer.document.is_saving(),
        Some(OpenDocument::Note(editor)) => editor.document.is_unsaved(),
        _ => false,
    })
}

fn folder_of(app: App, pane: &Pane) -> String {
    match parent_of(&pane.path) {
        "" => untrack(|| app.current_workspace()).map(|open| file_name(&open.root).to_owned()).unwrap_or_default(),
        folder => file_name(folder).to_owned(),
    }
}
