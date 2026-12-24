use super::shared::{InfoItem, NewItems, PasteItem, PathItems, RenameItems, RevealItem, TrashItem};
use crate::{
    state::{Overlay, use_app},
    widgets::{Glyph, MenuItem, MenuLine},
};
use leptos::prelude::*;
use model::file::folders_in;

#[component]
pub fn FolderItems(path: String) -> impl IntoView {
    let app = use_app();
    let path = StoredValue::new(path);
    let children = move |is_open: bool| {
        move |()| {
            let inner = app.tree.with_untracked(|tree| path.with_value(|path| folders_in(tree, path)));
            app.session.update(|session| session.sidebar.set_folders(&inner, is_open));
        }
    };
    let find = move |()| app.show_overlay(Overlay::QuickOpen { folder: Some(path.get_value()) });
    view! {
        <NewItems parent=path.get_value() />
        <MenuLine />
        <MenuItem label="Find in Folder…" glyph=Glyph::Search press=find />
        <RevealItem paths=vec![path.get_value()] />
        {app.is_desktop().then(|| view! {
            <MenuItem label="Open in Terminal" glyph=Glyph::Terminal press=move |()| app.open_system_terminal(path.get_value()) />
        })}
        <MenuItem label="Open in New Window (Solo)" glyph=Glyph::WindowPlus press=move |()| app.open_path_in_window(&path.get_value(), true) />
        <MenuLine />
        <RenameItems path=path.get_value() />
        <PasteItem folder=path.get_value() />
        <PathItems path=path.get_value() />
        <InfoItem path=path.get_value() />
        <MenuLine />
        <MenuItem label="Expand All Children" press=children(true) />
        <MenuItem label="Collapse All Children" press=children(false) />
        <MenuLine />
        <TrashItem paths=vec![path.get_value()] />
    }
}
