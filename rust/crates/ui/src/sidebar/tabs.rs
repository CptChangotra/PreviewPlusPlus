//! The open tabs as a list, in pages if they are many (Swift: VerticalTabsSpaceView.swift).

use super::{SpaceEmpty, SpaceHeader};
use crate::{
    browser,
    commands::Command,
    shell::TabMenu,
    state::{App, OpenDocument, use_app},
    widgets::{Glyph, Icon, IconButton, PopupAt, TagDot},
};
use leptos::{ev, html, prelude::*};
use model::{
    file::{file_name, file_stem, parent_of},
    session::{Pane, Tab},
};
use uuid::Uuid;

// As in `40-sidebar.css`.
const ROW: f64 = 38.0;
const SPACING: f64 = 2.0;
const PADDING: f64 = 6.0;
const FOOTER: f64 = 32.0;

/// How many tabs have room in a list of this height.
fn rows_per_page(height: f64, tabs: usize) -> usize {
    let list = height - 2.0 * PADDING + SPACING;
    let fitting = |height: f64| (height / (ROW + SPACING)).max(1.0) as usize;
    // Room for the page controls is made only if the full list does not fit.
    if tabs <= fitting(list) { fitting(list) } else { fitting(list - FOOTER) }
}

#[component]
pub fn OpenTabs() -> impl IntoView {
    let app = use_app();
    let tabs = Memo::new(move |_| app.session.with(|session| session.tabs.clone()));
    let is_empty = Memo::new(move |_| tabs.with(Vec::is_empty));
    let list = NodeRef::<html::Div>::new();
    let size = browser::use_size(list);
    let rows = Memo::new(move |_| rows_per_page(size.get().1, tabs.with(Vec::len)));
    let pages = Memo::new(move |_| tabs.with(Vec::len).div_ceil(rows.get()).max(1));
    let wanted = RwSignal::new(0);
    let page = Memo::new(move |_| wanted.get().min(pages.get() - 1));
    // The page with the active tab is shown whenever that is another one.
    let active = Memo::new(move |_| {
        let index = app.session.with(|session| session.tabs.iter().position(|tab| session.active_tab == Some(tab.id)));
        index.map(|index| index / rows.get())
    });
    Effect::new(move || {
        if let Some(page) = active.get() {
            wanted.set(page);
        }
    });
    let dragged = RwSignal::new(None::<Uuid>);
    let shown = move || {
        let (page, rows) = (page.get(), rows.get());
        let listed = tabs.get().into_iter().enumerate().skip(page * rows).take(rows);
        listed.map(|(index, tab)| view! { <TabRow index tab dragged /> }).collect_view()
    };
    view! {
        <SpaceHeader glyph=Glyph::Stack title="Open Tabs" />
        <div class="space-line"></div>
        <Show when=move || is_empty.get()>
            <SpaceEmpty glyph=Glyph::Stack title="No Open Tabs" text="Open files from the workspace or press Ctrl+T to start." />
        </Show>
        <div class="tab-list" class:hidden=is_empty node_ref=list>{shown}</div>
        <Show when=move || { pages.get() > 1 }>
            <footer class="tab-pages">
                <IconButton
                    glyph=Glyph::Back
                    label="Previous Page"
                    disabled=Signal::derive(move || page.get() == 0)
                    press=move |_| wanted.set(page.get_untracked() - 1)
                />
                <span>{move || format!("{} of {}", page.get() + 1, pages.get())}</span>
                <IconButton
                    glyph=Glyph::Forward
                    label="Next Page"
                    disabled=Signal::derive(move || page.get() + 1 == pages.get())
                    press=move |_| wanted.set(page.get_untracked() + 1)
                />
            </footer>
        </Show>
    }
}

#[component]
fn TabRow(index: usize, tab: Tab, dragged: RwSignal<Option<Uuid>>) -> impl IntoView {
    let app = use_app();
    let id = tab.id;
    let Some(pane) = tab.focused().cloned() else { return ().into_any() };
    let close = move || app.close_tab(id);
    let extension = pane.path.rsplit_once('.').map(|(_, extension)| extension.to_lowercase());
    let keys = u8::try_from(index + 1)
        .ok()
        .filter(|number| *number <= 9)
        .and_then(|number| untrack(|| Command::Tab(number).shown_keys(app)));
    let path = StoredValue::new(pane.path.clone());
    let tag = move || path.with_value(|path| app.tag_of(path));
    let menu = PopupAt::new(None);
    let target = RwSignal::new(Some(pane.id));
    let title = StoredValue::new(pane.title().to_owned());
    let drag_over = move |event: ev::DragEvent| {
        if let Some(moving) = dragged.get_untracked() {
            event.prevent_default();
            if moving != id {
                app.session.update(|session| session.move_tab(moving, id));
            }
        }
    };
    view! {
        <div
            class="tab-row"
            class:dragged=move || dragged.get() == Some(id)
            title=title.get_value()
            draggable="true"
            on:dragstart=move |event| {
                browser::carry(&event, &title.get_value());
                dragged.set(Some(id));
            }
            on:dragend=move |_| dragged.set(None)
            on:dragover=drag_over
            on:auxclick=move |event| if event.button() == 1 { close() }
            on:contextmenu=move |event| {
                event.prevent_default();
                menu.set(Some(browser::pointer(&event)));
            }
        >
            <button type="button" on:click=move |_| app.session.update(|session| session.active_tab = Some(id))>
                <strong>{name_of(&pane)}{is_unsaved(app, pane.id)}</strong>
                <small>{folder_of(app, &pane)}</small>
            </button>
            {tab.is_split().then(|| view! { <span class="tab-split" title="Part of a split group"><Icon glyph=Glyph::Split /></span> })}
            {move || tag().map(|tag| view! { <TagDot tag /> })}
            {extension.map(|extension| view! { <span class="badge">{extension}</span> })}
            {keys.map(|keys| view! { <kbd class="tab-keys">{keys.label()}</kbd> })}
            <IconButton glyph=Glyph::Close label=Command::CloseTab.hint(app, "Close Tab") press=move |_| close() />
            <TabMenu at=menu tab=id pane=target />
        </div>
    }
    .into_any()
}

fn name_of(pane: &Pane) -> String {
    if pane.is_file() { file_stem(&pane.path).to_owned() } else { pane.title().to_owned() }
}

fn folder_of(app: App, pane: &Pane) -> String {
    match parent_of(&pane.path) {
        "" => app.current_workspace().map(|workspace| file_name(&workspace.root).to_owned()).unwrap_or_default(),
        folder => file_name(folder).to_owned(),
    }
}

/// The dot next to the name of what is not saved yet.
fn is_unsaved(app: App, pane: Uuid) -> impl IntoView {
    let is_unsaved = Memo::new(move |_| match app.document(pane) {
        Some(OpenDocument::Pdf(viewer)) => viewer.document.is_saving(),
        Some(OpenDocument::Note(editor)) => editor.document.is_unsaved(),
        _ => false,
    });
    move || is_unsaved.get().then(|| view! { <span class="dirty-dot" title="Not saved yet"></span> })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pages_leave_room_for_their_controls() {
        // Five rows and the space between them.
        let height = 2.0 * PADDING + 5.0 * ROW + 4.0 * SPACING;
        assert_eq!(rows_per_page(height, 5), 5);
        assert_eq!(rows_per_page(height, 6), 4);
        assert_eq!(rows_per_page(0.0, 3), 1);
    }
}
