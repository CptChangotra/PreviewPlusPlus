use super::new_workspace::ColorChoice;
use crate::{api, state::use_app, widgets::Dialog};
use leptos::{prelude::*, task::spawn_local};
use model::{
    settings::{Settings, Theme},
    workspace::{Workspace, WorkspaceKind, WorkspaceUpdate},
};

#[component]
pub fn SettingsDialog() -> impl IntoView {
    let app = use_app();
    let change = move |edit: fn(&mut Settings, bool), on: bool| {
        app.settings.update(|settings| edit(settings, on));
        save(app);
    };
    let toggle = move |label: &'static str,
                       hint: &'static str,
                       get: fn(&Settings) -> bool,
                       set: fn(&mut Settings, bool)| {
        view! {
            <label class="setting">
                <input type="checkbox" prop:checked=move || app.settings.with(get) on:change=move |event| change(set, event_target_checked(&event)) />
                <span>{label}<small>{hint}</small></span>
            </label>
        }
    };
    let workspace = app.current_workspace().filter(|workspace| workspace.kind == WorkspaceKind::Folder);
    view! {
        <Dialog label="Settings" close=move |()| app.close_overlay()>
            <h2>"Settings"</h2>
            <ThemeChoice />
            <label class="setting">
                <span>"Text size in notes"</span>
                <input
                    type="range" min="12" max="24"
                    prop:value=move || app.settings.with(|settings| settings.editor_font_size.to_string())
                    on:input=move |event| {
                        if let Ok(size) = event_target_value(&event).parse() {
                            app.settings.update(|settings| settings.editor_font_size = size);
                            save(app);
                        }
                    }
                />
                <output>{move || app.settings.with(|settings| settings.editor_font_size)}</output>
            </label>
            {toggle("Line numbers", "In notes and text files", |s| s.line_numbers, |s, on| s.line_numbers = on)}
            {toggle("Dark PDF pages", "For PDFs you open from now on. Photos keep their colours", |s| s.dark_pdf_pages, |s, on| s.dark_pdf_pages = on)}
            {toggle("Pictures from the internet", "Notes may load them. Off keeps everything offline. Takes effect after reloading", |s| s.remote_images, |s, on| s.remote_images = on)}
            {toggle("“Ask” button", "Copies selected text as a question for a chat site", |s| s.ask_enabled, |s, on| s.ask_enabled = on)}
            {workspace.map(|workspace| view! { <WorkspaceSettings workspace /> })}
        </Dialog>
    }
}

fn save(app: crate::state::App) {
    let settings = app.settings.get_untracked();
    spawn_local(async move {
        if let Err(error) = api::save_settings(&settings).await {
            app.report(error);
        }
    });
}

#[component]
fn ThemeChoice() -> impl IntoView {
    let app = use_app();
    let options = [(Theme::System, "System"), (Theme::Light, "Light"), (Theme::Dark, "Dark")];
    view! {
        <div class="setting" role="group" aria-label="Appearance">
            <span>"Appearance"</span>
            <div class="segmented">{options.map(|(theme, label)| view! {
                <button
                    type="button"
                    class:active=move || app.settings.with(|settings| settings.theme == theme)
                    aria-pressed=move || app.settings.with(|settings| settings.theme == theme).to_string()
                    on:click=move |_| {
                        app.settings.update(|settings| settings.theme = theme);
                        save(app);
                    }
                >{label}</button>
            }).collect_view()}</div>
        </div>
    }
}

#[component]
fn WorkspaceSettings(workspace: Workspace) -> impl IntoView {
    let app = use_app();
    let id = workspace.id;
    let color = RwSignal::new(workspace.color);
    let update = move |change: WorkspaceUpdate| {
        spawn_local(async move {
            match api::update_workspace(id, &change).await {
                Ok(updated) => app.workspaces.update(|all| {
                    if let Some(known) = all.iter_mut().find(|known| known.id == id) {
                        *known = updated;
                    }
                }),
                Err(error) => app.report(error),
            }
        });
    };
    Effect::watch(
        move || color.get(),
        move |color, _, _| update(WorkspaceUpdate { color: Some(*color), name: None }),
        false,
    );
    view! {
        <h3>"This workspace"</h3>
        <label class="setting">
            <span>"Name"</span>
            <input
                type="text"
                value=workspace.name
                on:change=move |event| update(WorkspaceUpdate { name: Some(event_target_value(&event)), color: None })
            />
        </label>
        <p class="folder-path">{workspace.root}</p>
        <ColorChoice color />
        <div class="setting">
            <span>"Remove from the list"<small>"The folder and its files are not deleted"</small></span>
            <button type="button" on:click=move |_| { app.close_overlay(); app.remove_workspace(id) }>"Remove"</button>
        </div>
    }
}
