//! "New Group": a name, where it belongs, and a colour (Swift: NewGroupSheet in Sheets.swift).

use super::new_workspace::ColorChoice;
use crate::{
    state::{GROUP_NEEDS_TABS, use_app},
    widgets::{Dialog, Glyph, Icon},
};
use leptos::{ev, prelude::*};
use model::{
    name::name_problem,
    workspace::{NewGroup as Group, Workspace, WorkspaceColor},
};
use uuid::Uuid;

#[component]
pub fn NewGroup() -> impl IntoView {
    let app = use_app();
    let (home, workspaces, files) = untrack(|| (app.home(), app.folder_workspaces(), app.open_files_here()));
    let name = RwSignal::new(String::new());
    let parent = RwSignal::new(home.as_ref().map(|home| home.id));
    let color = RwSignal::new(home.as_ref().map_or(WorkspaceColor::Lavender, |home| home.color));
    let with_tabs = RwSignal::new(true);
    let problem = Memo::new(move |_| {
        app.workspaces.with(|all| {
            let others = all.iter().filter(|place| place.has_name()).map(|place| place.name.as_str());
            name_problem(&name.get(), others)
        })
    });
    let can_create = move || !name.with(|name| name.trim().is_empty()) && problem.with(Option::is_none);
    let count = files.len();
    let files = StoredValue::new(files);
    let submit = move |event: ev::SubmitEvent| {
        event.prevent_default();
        if !untrack(can_create) {
            return;
        }
        if !with_tabs.get_untracked() {
            return app.tell(GROUP_NEEDS_TABS);
        }
        app.close_overlay();
        app.create_group(Group {
            name: name.get_untracked().trim().to_owned(),
            parent: parent.get_untracked(),
            color: color.get_untracked(),
            files: files.get_value(),
        });
    };
    view! {
        <Dialog label="New Group" class="new-group" close=move |()| app.close_overlay()>
            <form on:submit=submit>
                <h2 class="with-icon"><Icon glyph=Glyph::Group />"New Group"</h2>
                <label>
                    "Group Name"
                    <input
                        type="text"
                        autocomplete="off"
                        autofocus
                        placeholder="e.g., Midterm Review or Reading List"
                        prop:value=name
                        on:input=move |event| name.set(event_target_value(&event))
                    />
                </label>
                {move || problem.get().map(|problem| view! { <p class="form-caption problem">{problem}</p> })}
                {match home {
                    Some(home) => view! { <Scope home parent name /> }.into_any(),
                    None => view! { <Home workspaces parent /> }.into_any(),
                }}
                <ColorChoice color />
                <label class="check-line">
                    <input type="checkbox" prop:checked=with_tabs disabled=count == 0 on:change=move |event| with_tabs.set(event_target_checked(&event)) />
                    {format!("Include currently open tabs ({count})")}
                </label>
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary" disabled=move || !can_create()>"Create Group"</button>
                </div>
            </form>
        </Dialog>
    }
}

/// Inside the open workspace, or on its own.
#[component]
fn Scope(home: Workspace, parent: RwSignal<Option<Uuid>>, name: RwSignal<String>) -> impl IntoView {
    let inside = Some(home.id);
    let label = format!("Inside {}", home.name);
    let option = move |value: Option<Uuid>, label: String| {
        view! {
            <button
                type="button"
                class:active=move || parent.get() == value
                aria-pressed=move || (parent.get() == value).to_string()
                on:click=move |_| parent.set(value)
            >{label}</button>
        }
    };
    let caption = move || {
        let name = name.get();
        let name = if name.trim().is_empty() { "Group" } else { name.trim() };
        if parent.get().is_some() {
            format!("Shows as {} >> {name}", home.name)
        } else {
            format!("Solo group — shows as {name} only")
        }
    };
    view! {
        <div class="form-field">
            <span>"Scope"</span>
            <div class="segmented" role="group" aria-label="Scope">
                {option(inside, label)}
                {option(None, "Solo Group".to_owned())}
            </div>
            <p class="form-caption">{caption}</p>
        </div>
    }
}

/// The workspace of a group that is made in a Solo window.
#[component]
fn Home(workspaces: Vec<Workspace>, parent: RwSignal<Option<Uuid>>) -> impl IntoView {
    view! {
        <label>
            "Workspace"
            <select on:change=move |event| parent.set(event_target_value(&event).parse().ok())>
                <option value="">"Solo"</option>
                {workspaces.into_iter().map(|home| view! { <option value=home.id.to_string()>{home.name}</option> }).collect_view()}
            </select>
        </label>
    }
}
