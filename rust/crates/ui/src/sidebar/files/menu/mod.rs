//! What can be done with files, a folder or the whole workspace (Swift: ContextMenuBuilders.swift).

mod file;
mod folder;
mod shared;
mod workspace;

use crate::widgets::{Menu, PopupAt};
use file::{FileItems, SeveralItems};
use folder::FolderItems;
use leptos::prelude::*;
use workspace::WorkspaceItems;

#[derive(Clone, Debug, PartialEq)]
pub enum MenuTarget {
    Workspace,
    Folder(String),
    File(String),
    Several(Vec<String>),
}

/// One menu for the whole tree.
#[component]
pub fn FileMenu(at: PopupAt, target: RwSignal<MenuTarget>) -> impl IntoView {
    view! {
        <Menu at>
            {move || match target.get() {
                MenuTarget::Workspace => view! { <WorkspaceItems /> }.into_any(),
                MenuTarget::Folder(path) => view! { <FolderItems path /> }.into_any(),
                MenuTarget::File(path) => view! { <FileItems path /> }.into_any(),
                MenuTarget::Several(paths) => view! { <SeveralItems paths /> }.into_any(),
            }}
        </Menu>
    }
}
