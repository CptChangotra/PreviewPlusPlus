//! The menu of a tab (Swift: TabContextMenu in ContextMenuBuilders.swift).

use crate::{
    commands::{Command, FloatItem, TagMenu},
    state::{Draft, use_app},
    widgets::{Glyph, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::prelude::*;
use model::{
    document::DocumentKind,
    session::{Pane, Session, SidebarPanel, Tab},
};
use uuid::Uuid;

/// `pane` is the one that was clicked.
#[component]
pub fn TabMenu(at: PopupAt, tab: Uuid, pane: RwSignal<Option<Uuid>>) -> impl IntoView {
    let app = use_app();
    let known = move || app.session.with(|session| session.tabs.iter().find(|known| known.id == tab).cloned());
    // Beside the names, the click means the pane with the focus.
    let clicked = move || pane.get().and_then(|pane| app.pane(pane)).or_else(|| app.pane(known()?.focused_pane));
    let items = move || {
        let (Some(known), Some(clicked)) = (known(), clicked()) else { return ().into_any() };
        view! {
            <ClosingItems tab />
            <MenuLine />
            <MenuItem
                label=if known.pinned { "Unpin Tab" } else { "Pin Tab" }
                glyph=if known.pinned { Glyph::PinFilled } else { Glyph::Pin }
                press=move |()| app.session.update(|session| session.toggle_pin(tab))
            />
            <MenuLine />
            <SplitItems tab=known pane=clicked.id />
            <MenuLine />
            <MovingItems pane=clicked.id />
            <DocumentItems tab pane=clicked.id kind=clicked.kind path=clicked.path />
        }
        .into_any()
    };
    view! { <Menu at>{items}</Menu> }
}

#[component]
fn ClosingItems(tab: Uuid) -> impl IntoView {
    let app = use_app();
    let change = move |change: fn(&mut Session, Uuid)| move |()| app.close(move |session| change(session, tab));
    let others = move |is_right: bool| {
        app.session.with(|session| {
            let index = session.tabs.iter().position(|known| known.id == tab).unwrap_or_default();
            let mut all = session.tabs.iter().enumerate();
            !all.any(|(other, known)| !known.pinned && if is_right { other > index } else { other != index })
        })
    };
    view! {
        <MenuItem label="Close Tab" glyph=Glyph::Close press=change(Session::close_tab) />
        <MenuItem label="Close Other Tabs" disabled=Signal::derive(move || others(false)) press=change(Session::close_others) />
        <MenuItem label="Close Tabs to the Right" disabled=Signal::derive(move || others(true)) press=change(Session::close_to_the_right) />
        <MenuItem label="Close All Tabs" press=change(|session, _| session.close_all()) />
    }
}

#[component]
fn SplitItems(tab: Tab, pane: Uuid) -> impl IntoView {
    let app = use_app();
    let id = tab.id;
    let change = move |change: fn(&mut Session, Uuid)| move |()| app.session.update(|session| change(session, id));
    let window = move |()| {
        if let Some(pane) = untrack(|| app.pane(pane)) {
            app.open_path_in_window(&pane.path, false);
        }
    };
    let file = untrack(|| app.pane(pane)).filter(|pane| pane.is_file());
    let window = file.map(|file| {
        view! {
            <FloatItem path=file.path />
            <MenuItem label="Open in New Window (Solo)" glyph=Glyph::WindowPlus press=window />
        }
    });
    if tab.is_split() {
        return view! {
            <MenuItem label="Swap Left ↔ Right" press=change(Session::swap_panes) />
            <MenuItem label="Separate Tabs (Unsplit)" press=change(Session::unsplit) />
            <MenuItem label="Close Pane from Split" press=move |()| app.session.update(|session| session.separate(pane)) />
            <MenuItem label="Equalize Pane Sizes" press=change(Session::equalize) />
            {window}
        }
        .into_any();
    }
    let is_active = untrack(|| app.session.with(|session| session.active_tab == Some(id)));
    let has_split = untrack(|| app.session.with(|session| session.active().is_some_and(Tab::is_split)));
    let (room, target) = untrack(|| (app.pane_room(), app.target_split()));
    let Some(target) = target else {
        let split = (!is_active && room >= 2).then(
            || view! { <MenuItem label="Open in Split Pane" glyph=Glyph::Split press=change(Session::split_with) /> },
        );
        return view! { {split} {window} }.into_any();
    };
    // The names of a split view that is open or was open before.
    let (split, count) = (target.id, target.panes.len());
    let add = (count < room).then(|| {
        view! {
            <MenuItem label="Add New Split Pane" press=move |()| app.session.update(|session| session.join(id, split)) />
        }
    });
    let swap = |(index, pane): (usize, Pane)| {
        let label = match index {
            0 => "Swap Left Pane".to_owned(),
            index if index + 1 == count => "Swap Right Pane".to_owned(),
            index => format!("Swap Pane {}", index + 1),
        };
        view! { <MenuItem label press=move |()| app.session.update(|session| session.exchange(id, pane.id)) /> }
    };
    let new_split = !has_split && !is_active && room >= 2;
    view! {
        {add}
        {target.panes.into_iter().enumerate().map(swap).collect_view()}
        {new_split.then(|| view! { <MenuItem label="Open in New Split Group" press=change(Session::split_with) /> })}
        {window}
    }
    .into_any()
}

#[component]
fn MovingItems(pane: Uuid) -> impl IntoView {
    let app = use_app();
    let stays = move |by| Signal::derive(move || !app.session.with(|session| session.can_shift(pane, by)));
    let shift = move |by| move |()| app.session.update(|session| session.shift(pane, by));
    view! {
        <MenuItem label="Move Tab Left" glyph=Glyph::Back disabled=stays(-1) press=shift(-1) />
        <MenuItem label="Move Tab Right" glyph=Glyph::Forward disabled=stays(1) press=shift(1) />
    }
}

#[component]
fn DocumentItems(tab: Uuid, pane: Uuid, kind: DocumentKind, path: String) -> impl IntoView {
    let app = use_app();
    if kind == DocumentKind::Graph {
        return ().into_any();
    }
    let path = StoredValue::new(path);
    let select = move || {
        app.session.update(|session| {
            session.active_tab = Some(tab);
            session.focus(pane);
        });
    };
    let toggle = move |()| {
        select();
        request_animation_frame(move || Command::ToggleReadOnly.run(app));
    };
    let sections = move |()| {
        select();
        Command::Space(SidebarPanel::Sections).run(app);
    };
    let own = match kind {
        DocumentKind::Markdown => Some(
            view! {
                <MenuLine />
                <MenuItem label="Toggle Edit / Read Only" glyph=Glyph::Book press=toggle />
            }
            .into_any(),
        ),
        DocumentKind::Pdf | DocumentKind::Epub => Some(
            view! {
                <MenuLine />
                <MenuItem
                    label=if kind == DocumentKind::Epub { "Show Table of Contents" } else { "Show Table of Sections" }
                    glyph=Glyph::List
                    press=sections
                />
            }
            .into_any(),
        ),
        _ => None,
    };
    let is_native = app.capabilities.with_untracked(|capabilities| capabilities.native_dialogs);
    view! {
        {own}
        <MenuLine />
        <TagMenu path=path.get_value() />
        <MenuItem label="Copy Path" glyph=Glyph::Link press=move |()| app.copy_paths(&[path.get_value()], false) />
        <MenuItem label="Copy Relative Path" glyph=Glyph::Link press=move |()| app.copy_paths(&[path.get_value()], true) />
        <MenuItem label="Reveal in Sidebar" glyph=Glyph::Sidebar press=move |()| app.reveal_in_sidebar(&path.get_value()) />
        {is_native.then(|| view! {
            <MenuItem label="Show in Files" glyph=Glyph::Folder press=move |()| app.reveal(vec![path.get_value()]) />
        })}
        <MenuItem label="Rename…" glyph=Glyph::Pencil press=move |()| app.begin(Draft::Rename { path: path.get_value() }) />
    }
    .into_any()
}
