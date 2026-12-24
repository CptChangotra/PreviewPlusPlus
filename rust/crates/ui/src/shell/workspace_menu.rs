//! The workspace switcher.

use crate::{
    api,
    state::{Overlay, use_app},
    widgets::{Glyph, Icon, Menu, MenuItem, MenuLine, PopupAt},
};
use leptos::{prelude::*, task::spawn_local};
use model::workspace::{Workspace, WorkspaceKind};

#[component]
pub fn WorkspaceMenu() -> impl IntoView {
    let app = use_app();
    let at = PopupAt::new(None);
    let name = move || match app.current_workspace() {
        Some(workspace) if workspace.kind == WorkspaceKind::Solo => "Single file".to_owned(),
        Some(workspace) => workspace.name,
        None => "No workspace".to_owned(),
    };
    let open = move |event: web_sys::MouseEvent| {
        let button = event.current_target().map(wasm_bindgen::JsCast::unchecked_into::<web_sys::Element>);
        at.set(
            button.map(|button| button.get_bounding_client_rect()).map(|bounds| (bounds.left(), bounds.bottom() + 4.0)),
        );
    };
    let folders = move || {
        app.workspaces.get().into_iter().filter(|workspace| workspace.kind == WorkspaceKind::Folder).collect::<Vec<_>>()
    };
    let native = move || app.capabilities.get().native_dialogs;
    let sign_out = move |()| {
        spawn_local(async move {
            let _ = api::logout().await;
            app.screen.set(crate::state::Screen::SignIn);
        });
    };
    view! {
        <button type="button" class="workspace-button" aria-haspopup="menu" on:click=open>
            <span class="workspace-dot"></span>
            <span class="workspace-name">{name}</span>
            <Icon glyph=Glyph::ChevronDown />
        </button>
        <Menu at>
            <For each=folders key=|workspace| (workspace.id, workspace.name.clone(), workspace.color) let(workspace)>
                <WorkspaceItem workspace />
            </For>
            <MenuLine />
            <MenuItem label="Add a folder…" glyph=Glyph::Plus press=move |()| app.show_overlay(Overlay::NewWorkspace) />
            <Show when=native>
                <MenuItem label="Open a single file…" glyph=Glyph::Document press=move |()| app.pick_document() />
            </Show>
            <MenuItem label="Check for updates" glyph=Glyph::Download press=move |()| app.check_for_updates() />
            <Show when=move || app.capabilities.get().password>
                <MenuItem label="Sign out" press=sign_out />
            </Show>
        </Menu>
    }
}

#[component]
fn WorkspaceItem(workspace: Workspace) -> impl IntoView {
    let app = use_app();
    let id = workspace.id;
    view! {
        <button
            type="button"
            role="menuitem"
            class="menu-item"
            class:current=move || app.workspace.get() == Some(id)
            title=workspace.root
            on:click=move |_| app.switch_to(id)
        >
            <span class="menu-glyph"><span class="workspace-dot" style:background=workspace.color.css()></span></span>
            <span class="menu-label">{workspace.name}</span>
        </button>
    }
}
