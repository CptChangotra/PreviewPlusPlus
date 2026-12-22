//! What can be done with a file or folder.

use crate::{
    browser,
    state::use_app,
    widgets::{Glyph, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{prelude::*, task::spawn_local};
use model::{
    document::StatusTag,
    file::{FileOperation, parent_of},
};

#[derive(Clone, Debug, PartialEq)]
pub struct MenuTarget {
    pub path: String,
    pub is_folder: bool,
    pub tag: Option<StatusTag>,
}

/// One menu for the whole tree. Without a target it is about the top folder.
#[component]
pub fn FileMenu(at: PopupAt, target: RwSignal<Option<MenuTarget>>) -> impl IntoView {
    let app = use_app();
    let folder = move || match target.get_untracked() {
        Some(target) if target.is_folder => target.path,
        Some(target) => parent_of(&target.path).to_owned(),
        None => String::new(),
    };
    view! {
        <Menu at>
            {move || target.get().map(|target| view! { <TargetItems target /> <MenuLine /> })}
            <MenuItem label="New note…" glyph=Glyph::Note press=move |()| app.ask_new_note(folder()) />
            <MenuItem label="New PDF…" glyph=Glyph::Document press=move |()| app.ask_new_pdf(folder()) />
            <MenuItem label="New folder…" glyph=Glyph::Folder press=move |()| app.ask_new_folder(folder()) />
        </Menu>
    }
}

#[component]
fn TargetItems(target: MenuTarget) -> impl IntoView {
    let app = use_app();
    let path = StoredValue::new(target.path);
    let is_native = app.capabilities.with_untracked(|capabilities| capabilities.native_dialogs);
    let reveal = move |()| {
        let Some(project) = app.project() else { return };
        spawn_local(async move {
            if let Err(error) = project.reveal(&path.get_value()).await {
                app.report(error);
            }
        });
    };
    let download = move |()| {
        if let Some(project) = app.project() {
            browser::download(&project.download_url(&path.get_value()));
        }
    };
    let for_files = (!target.is_folder).then(|| {
        let tags = StatusTag::ALL.map(|tag| {
            let is_set = target.tag == Some(tag);
            let next = if is_set { None } else { Some(tag) };
            view! { <MenuItem label=tag.label() checked=is_set press=move |()| app.set_tag(path.get_value(), next) /> }
        });
        view! {
            <MenuItem label="Open beside" glyph=Glyph::Split hint="Ctrl+Click" press=move |()| app.open_beside(&path.get_value()) />
            <MenuItem label="Duplicate" glyph=Glyph::Copy press=move |()| app.operate(FileOperation::Duplicate { path: path.get_value() }, |_| {}) />
            {(!is_native).then(|| view! { <MenuItem label="Download" press=download /> })}
            <MenuLine />
            {tags.collect_view()}
            <MenuLine />
        }
    });
    view! {
        {for_files}
        {is_native.then(|| view! { <MenuItem label="Show in file manager" press=reveal /> })}
        <MenuItem label="Rename…" hint="F2" press=move |()| app.ask_rename(path.get_value()) />
        <MenuItem label="Move to trash" glyph=Glyph::Trash hint="Del" danger=true press=move |()| app.ask_trash(path.get_value()) />
    }
}
