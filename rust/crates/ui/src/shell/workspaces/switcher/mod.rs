//! The list of workspaces and groups below the pill (Swift: WorkspaceSwitcherPopoverView.swift).

mod colors;
mod group_row;
mod workspace_row;

use crate::{
    commands::Command,
    state::{App, Overlay, use_app},
    widgets::{Glyph, Icon},
};
use colors::Colors;
use group_row::GroupRow;
use leptos::prelude::*;
use uuid::Uuid;
use workspace_row::WorkspaceRow;

/// What the rows share.
#[derive(Clone, Copy)]
struct List {
    close: Callback<()>,
    /// The group that is being dragged onto a workspace.
    dragged: RwSignal<Option<Uuid>>,
}

impl List {
    /// The list closes first. The action may open something itself.
    fn then(self, app: App, action: impl FnOnce(App) + 'static) {
        self.close.run(());
        request_animation_frame(move || action(app));
    }
}

#[component]
pub fn Switcher(#[prop(into)] close: Callback<()>) -> impl IntoView {
    let app = use_app();
    let list = List { close, dragged: RwSignal::new(None) };
    let rows = move || {
        let workspaces = app.folder_workspaces().into_iter().enumerate();
        workspaces.map(|(index, workspace)| view! { <WorkspaceRow number=index + 1 workspace list /> }).collect_view()
    };
    let back = move || {
        app.current_group().and_then(|_| app.home()).map(|home| {
            view! {
                <button type="button" class="switcher-row back" on:click=move |_| list.then(app, App::exit_group)>
                    <Icon glyph=Glyph::Undo />
                    <span class="switcher-name"><strong>{format!("Back to {}", home.name)}</strong></span>
                </button>
            }
        })
    };
    let solo_groups = move || {
        let groups = app.solo_groups();
        (!groups.is_empty()).then(|| {
            view! {
                <h2>"Solo Groups"</h2>
                {groups.into_iter().map(|group| view! { <GroupRow group list /> }).collect_view()}
            }
        })
    };
    view! {
        <div class="switcher-list">
            {back}
            <h2>"Workspaces"</h2>
            {rows}
            <Show when=move || app.folder_workspaces().is_empty()>
                <p class="switcher-empty">"No saved workspaces yet"</p>
            </Show>
            {solo_groups}
        </div>
        <Show when=move || app.current_workspace().is_some_and(|place| place.has_name())>
            <Colors />
        </Show>
        <div class="switcher-buttons">
            <button type="button" on:click=move |_| list.then(app, |app| Command::NewGroup.run(app))>"New Group…"</button>
            <span class="pill-gap"></span>
            <button type="button" on:click=move |_| list.then(app, |app| Command::OpenWorkspace.run(app))>"Folder…"</button>
            <button type="button" class="primary" on:click=move |_| list.then(app, |app| app.show_overlay(Overlay::NewWorkspace))>
                "New Workspace…"
            </button>
        </div>
    }
}
