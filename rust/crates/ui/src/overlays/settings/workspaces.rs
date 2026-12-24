//! "Workspaces": the list at the left, the chosen one at the right.

use super::{form::Toggle, workspace::WorkspaceEditor};
use crate::{
    state::{Overlay, delete_workspace_question, use_app},
    widgets::{Glyph, Icon, IconButton},
};
use leptos::prelude::*;
use model::{
    file::file_name,
    workspace::{Workspace, WorkspaceKind, WorkspaceUpdate},
};

#[component]
pub fn Workspaces() -> impl IntoView {
    let app = use_app();
    let all = Memo::new(move |_| {
        let mut all = app.workspaces.get();
        all.retain(|workspace| workspace.kind == WorkspaceKind::Folder);
        all
    });
    let chosen = RwSignal::new(app.workspace.get_untracked());
    let index = Memo::new(move |_| {
        let id = chosen.get();
        all.with(|all| all.iter().position(|workspace| Some(workspace.id) == id).unwrap_or(0))
    });
    let current = Memo::new(move |_| all.with(|all| all.get(index.get()).cloned()));
    let id = Memo::new(move |_| current.with(|workspace| workspace.as_ref().map(|workspace| workspace.id)));
    let move_by = move |by: i64| {
        if let Some(id) = id.get_untracked() {
            app.change_workspace(id, WorkspaceUpdate { move_by: by, ..Default::default() });
        }
    };
    let delete = move |()| {
        if let Some(workspace) = current.get_untracked() {
            app.ask(delete_workspace_question(app, &workspace));
        }
    };
    let is_first = Signal::derive(move || index.get() == 0);
    let is_last = Signal::derive(move || index.get() + 1 == all.with(Vec::len));
    let row = move |(position, workspace): (usize, Workspace)| {
        let id = workspace.id;
        view! {
            <button type="button" class="switcher-row" class:current=move || index.get() == position on:click=move |_| chosen.set(Some(id))>
                <span class="number">{position + 1}</span>
                <span class="workspace-dot" style:background=workspace.color.css()></span>
                <span class="switcher-name"><strong>{workspace.name}</strong><small>{file_name(&workspace.root).to_owned()}</small></span>
            </button>
        }
    };
    view! {
        <div class="workspace-settings">
            <div class="workspace-list">
                <div class="workspace-rows">{move || all.get().into_iter().enumerate().map(row).collect_view()}</div>
                <footer>
                    <IconButton glyph=Glyph::Plus label="New Workspace" press=move |_| app.show_overlay(Overlay::NewWorkspace) />
                    <Show when=move || id.get().is_some()>
                        <IconButton glyph=Glyph::ChevronUp label="Move Up" disabled=is_first press=move |_| move_by(-1) />
                        <IconButton glyph=Glyph::ChevronDown label="Move Down" disabled=is_last press=move |_| move_by(1) />
                        <span class="pill-gap"></span>
                        <span class="delete"><IconButton glyph=Glyph::Trash label="Delete Workspace" press=move |_| delete(()) /></span>
                    </Show>
                </footer>
            </div>
            <div class="workspace-editor">
                {move || {
                    // Built anew for another workspace, but not while one is being changed.
                    match id.get() {
                        Some(id) => view! { <WorkspaceEditor id delete=Callback::new(delete) /> }.into_any(),
                        None => view! {
                            <div class="space-empty">
                                <Icon glyph=Glyph::Folder />
                                <strong>"No Workspaces"</strong>
                                <p>"Click + below to create a workspace."</p>
                            </div>
                        }.into_any(),
                    }
                }}
            </div>
        </div>
        <div class="form-rows">
            <Toggle
                label="Offer workspaces when a window opens"
                note="Without it, new windows and files from other programs open in Solo at once."
                get=|s| s.offer_workspaces
                set=|s, on| s.offer_workspaces = on
            />
        </div>
    }
}
