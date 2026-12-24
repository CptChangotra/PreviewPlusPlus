//! "New Workspace": a name, a colour and a folder (Swift: NewWorkspaceSheet in Sheets.swift).

use crate::{
    api,
    state::use_app,
    widgets::{Dialog, Glyph, Icon},
};
use leptos::{ev, prelude::*, task::spawn_local};
use model::{
    file::file_name,
    workspace::{FolderListing, NewWorkspace, WorkspaceColor},
};

#[component]
pub fn NewWorkspaceDialog() -> impl IntoView {
    let app = use_app();
    let name = RwSignal::new(String::new());
    let folder = RwSignal::new(None::<String>);
    let color = RwSignal::new(app.next_color());
    let is_native = app.capabilities.with_untracked(|capabilities| capabilities.native_dialogs);
    let pick = move |_| {
        spawn_local(async move {
            match api::pick_folder(untrack(|| app.dialog_folder()).as_deref()).await {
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
            let name = name.get_untracked().trim().to_owned();
            app.create_workspace(NewWorkspace { name, root, color: color.get_untracked() });
        }
    };
    let folder_name = move || folder.with(|folder| folder.as_deref().map(|path| file_name(path).to_owned()));
    view! {
        <Dialog label="New Workspace" class="small" close=move |()| app.close_overlay()>
            <form on:submit=submit>
                <h2>"📚 New Workspace"</h2>
                <label>
                    "Name"
                    <input
                        type="text"
                        autocomplete="off"
                        placeholder=move || folder_name().unwrap_or_else(|| "e.g., CS201 Algorithms".to_owned())
                        prop:value=name
                        on:input=move |event| name.set(event_target_value(&event))
                    />
                </label>
                <ColorChoice color />
                <div class="folder-choice">
                    <span>"Folder"</span>
                    {if is_native {
                        view! {
                            <div class="folder-line">
                                <Icon glyph=Glyph::Folder />
                                <span title=folder>{move || folder_name().unwrap_or_else(|| "No folder chosen".to_owned())}</span>
                                <button type="button" on:click=pick>"Choose…"</button>
                            </div>
                        }.into_any()
                    } else {
                        view! { <FolderBrowser folder /> }.into_any()
                    }}
                </div>
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary" disabled=move || folder.with(Option::is_none)>"Create"</button>
                </div>
            </form>
        </Dialog>
    }
}

/// Walks through the server's folders, for when there is no native dialog.
#[component]
pub fn FolderBrowser(folder: RwSignal<Option<String>>) -> impl IntoView {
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
            <legend>"Color"</legend>
            {WorkspaceColor::ALL.map(|option| view! {
                <button
                    type="button"
                    class="color-dot"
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
