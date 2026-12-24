//! Name, colour and folder of one workspace.

use super::{
    super::new_workspace::{ColorChoice, FolderBrowser},
    form::Section,
};
use crate::{api, state::use_app};
use leptos::{ev, prelude::*, task::spawn_local};
use model::{name::name_problem, workspace::WorkspaceUpdate};
use uuid::Uuid;

#[component]
pub fn WorkspaceEditor(id: Uuid, delete: Callback<()>) -> impl IntoView {
    let app = use_app();
    let find = move || app.workspaces.with(|all| all.iter().find(|workspace| workspace.id == id).cloned());
    let Some(start) = untrack(find) else { return ().into_any() };
    let saved = Memo::new(move |_| find().map(|workspace| workspace.name).unwrap_or_default());
    let name = RwSignal::new(start.name);
    let color = RwSignal::new(start.color);
    Effect::watch(
        move || color.get(),
        move |color, _, _| {
            app.change_workspace(id, WorkspaceUpdate { color: Some(*color), ..Default::default() });
        },
        false,
    );
    let problem = Memo::new(move |_| {
        app.workspaces.with(|all| {
            let others = all.iter().filter(|workspace| workspace.id != id).map(|workspace| workspace.name.as_str());
            name_problem(&name.get(), others)
        })
    });
    let can_save = move || {
        let name = name.get();
        !name.trim().is_empty() && name.trim() != saved.get() && problem.get().is_none()
    };
    let save = move |event: ev::SubmitEvent| {
        event.prevent_default();
        if untrack(can_save) {
            let name = name.get_untracked().trim().to_owned();
            app.change_workspace(id, WorkspaceUpdate { name: Some(name), ..Default::default() });
        }
    };
    let open = move |_| {
        app.close_overlay();
        app.switch_to(id);
    };
    let open_in_window = move |_| {
        app.close_overlay();
        app.open_place_in_window(id);
    };
    view! {
        <Section title="Identity">
            <form class="form-row" on:submit=save>
                <label for="workspace-name">"Name"</label>
                <input
                    id="workspace-name"
                    type="text"
                    autocomplete="off"
                    prop:value=name
                    on:input=move |event| name.set(event_target_value(&event))
                />
                <button type="submit" disabled=move || !can_save()>"Save"</button>
            </form>
            {move || problem.get().map(|problem| view! { <p class="form-caption problem">{problem}</p> })}
            <div class="form-row"><span>"Color"</span><ColorChoice color /></div>
        </Section>
        <FolderSection id />
        <div class="form-buttons">
            <button type="button" on:click=open>"Open Workspace"</button>
            <button type="button" on:click=open_in_window>"Open in New Window"</button>
            <span class="pill-gap"></span>
            <button type="button" class="dangerous" on:click=move |_| delete.run(())>"Delete Workspace…"</button>
        </div>
    }
    .into_any()
}

#[component]
fn FolderSection(id: Uuid) -> impl IntoView {
    let app = use_app();
    let root = Memo::new(move |_| {
        app.workspaces
            .with(|all| all.iter().find(|workspace| workspace.id == id).map(|workspace| workspace.root.clone()))
    });
    let is_native = app.capabilities.with_untracked(|capabilities| capabilities.native_dialogs);
    let groups = move || match app.groups_in(id).len() {
        1 => "1 workspace group".to_owned(),
        count => format!("{count} workspace groups"),
    };
    // The folder being looked for, where there is no native dialog.
    let browsing = RwSignal::new(false);
    let folder = RwSignal::new(None::<String>);
    let link = move |root: String| {
        browsing.set(false);
        app.change_workspace(id, WorkspaceUpdate { root: Some(root), ..Default::default() });
    };
    let change = move |_| {
        if !is_native {
            return browsing.update(|browsing| *browsing ^= true);
        }
        let start = root.get_untracked();
        spawn_local(async move {
            match api::pick_folder(start.as_deref()).await {
                Ok(Some(path)) => link(path),
                Ok(None) => {}
                Err(error) => app.report(error),
            }
        });
    };
    let reveal = move |_| {
        spawn_local(async move {
            if let Err(error) = api::Project(id).reveal(&[String::new()]).await {
                app.report(error);
            }
        });
    };
    view! {
        <Section title="Folder & Contents">
            <div class="form-row"><span>"Linked Folder"</span><small class="form-path">{root}</small></div>
            <div class="form-row start">
                <button type="button" on:click=change>"Change Folder…"</button>
                {is_native.then(|| view! { <button type="button" on:click=reveal>"Show in Files"</button> })}
            </div>
            <div class="form-row"><span>"Groups"</span><small>{groups}</small></div>
            <Show when=move || browsing.get()>
                <div class="form-block">
                    <FolderBrowser folder />
                    <button
                        type="button"
                        class="primary"
                        disabled=move || folder.with(Option::is_none)
                        on:click=move |_| folder.get_untracked().into_iter().for_each(link)
                    >"Use This Folder"</button>
                </div>
            </Show>
        </Section>
    }
}
