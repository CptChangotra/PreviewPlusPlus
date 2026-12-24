use super::shared::{NewItems, PasteItem, RevealItem};
use crate::{
    commands::{Command, CommandItem},
    state::use_app,
    widgets::{Glyph, MenuItem, MenuLine},
};
use leptos::prelude::*;

/// The menu of the empty space below the files.
#[component]
pub fn WorkspaceItems() -> impl IntoView {
    let app = use_app();
    let has_folder = untrack(|| app.current_workspace()).is_some_and(|place| place.has_folder());
    let refresh = move |()| leptos::task::spawn_local(app.refresh_tree());
    let collapse = move |()| app.session.update(|session| session.sidebar.expanded_folders.clear());
    // The list of a group has no folder for new files. They go to the workspace.
    let folder = untrack(|| app.top_folder());
    let pasted = folder.clone();
    view! {
        <NewItems parent=folder />
        <MenuLine />
        {(!has_folder).then(|| view! { <CommandItem command=Command::OpenWorkspace /> <MenuLine /> })}
        <CommandItem command=Command::QuickOpen title="Find in Workspace…" />
        <CommandItem command=Command::GraphView title="Open Graph View" />
        {has_folder.then(|| view! {
            <RevealItem paths=vec![String::new()] />
            <MenuItem label="Copy Path" glyph=Glyph::Link press=move |()| app.copy_paths(&[String::new()], false) />
            <PasteItem folder=pasted />
        })}
        <MenuItem label="Refresh" glyph=Glyph::RotateRight press=refresh />
        <MenuItem label="Collapse All" press=collapse />
        <MenuLine />
        <MenuItem label="Close Workspace" glyph=Glyph::Close press=move |()| app.close_workspace() />
    }
}
