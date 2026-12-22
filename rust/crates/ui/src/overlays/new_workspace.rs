//! Choosing the folder of a new workspace.

use crate::{
    api,
    state::use_app,
    widgets::{Dialog, Glyph, Icon},
};
use leptos::{ev, prelude::*, task::spawn_local};
use model::workspace::{FolderListing, NewWorkspace, WorkspaceColor};

#[component]
pub fn NewWorkspaceDialog() -> impl IntoView {
    let app = use_app();
    let folder = RwSignal::new(None::<String>);
    let color = RwSignal::new(next_color(app.workspaces.with_untracked(Vec::len)));
    let native = app.capabilities.get_untracked().native_dialogs;
    let pick = move || {
        spawn_local(async move {
            match api::pick_folder().await {
                Ok(Some(path)) => folder.set(Some(path)),
                Ok(None) => {}
                Err(error) => app.report(error),
            }
        });
    };
    let submit = move |event: ev::SubmitEvent| {
        event.prevent_default();
        if let Some(root) = folder.get_untracked() {
            app.close_overlay();
            app.create_workspace(NewWorkspace { name: String::new(), root, color: color.get_untracked() });
        }
    };
    view! {
        <Dialog label="Add a folder" close=move |()| app.close_overlay()>
            <form on:submit=submit>
                <h2>"Add a folder"</h2>
                <p>"Its files stay where they are. Nothing is moved or copied."</p>
                {if native {
                    view! {
                        <button type="button" class="folder-choice" on:click=move |_| pick()>
                            <Icon glyph=Glyph::Folder />
                            {move || folder.get().unwrap_or_else(|| "Choose…".to_owned())}
                        </button>
                    }.into_any()
                } else {
                    view! { <FolderBrowser folder /> }.into_any()
                }}
                <ColorChoice color />
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary" disabled=move || folder.get().is_none()>"Add folder"</button>
                </div>
            </form>
        </Dialog>
    }
}

/// Neighbouring workspaces should not look alike.
fn next_color(existing: usize) -> WorkspaceColor {
    WorkspaceColor::ALL[existing % WorkspaceColor::ALL.len()]
}

/// Walks through the server's folders, for when there is no native dialog.
#[component]
fn FolderBrowser(folder: RwSignal<Option<String>>) -> impl IntoView {
    let app = use_app();
    let listing = RwSignal::new(None::<FolderListing>);
    let go = move |path: Option<String>| {
        spawn_local(async move {
            match api::folders(path.as_deref()).await {
                Ok(found) => {
                    folder.set(Some(found.path.clone()));
                    listing.set(Some(found));
                }
                Err(error) => app.report(error),
            }
        });
    };
    go(None);
    let rows = move || {
        listing.get().map(|listing| {
            let up = listing.parent.map(|parent| view! {
                <li><button type="button" on:click=move |_| go(Some(parent.clone()))><Icon glyph=Glyph::Back />"Up"</button></li>
            });
            let base = listing.path;
            let inside = listing.folders.into_iter().map(|name| {
                let path = format!("{}/{name}", base.trim_end_matches('/'));
                view! {
                    <li><button type="button" on:click=move |_| go(Some(path.clone()))><Icon glyph=Glyph::Folder />{name}</button></li>
                }
            });
            view! { {up} {inside.collect_view()} }
        })
    };
    view! {
        <p class="folder-path">{move || folder.get()}</p>
        <ul class="folder-list">{rows}</ul>
    }
}

#[component]
pub fn ColorChoice(color: RwSignal<WorkspaceColor>) -> impl IntoView {
    view! {
        <fieldset class="color-choice">
            <legend>"Colour"</legend>
            {WorkspaceColor::ALL.map(|option| view! {
                <button
                    type="button"
                    class="swatch"
                    class:active=move || color.get() == option
                    style:background=option.css()
                    title=option.label()
                    aria-label=option.label()
                    aria-pressed=move || (color.get() == option).to_string()
                    on:click=move |_| color.set(option)
                ></button>
            }).collect_view()}
        </fieldset>
    }
}
