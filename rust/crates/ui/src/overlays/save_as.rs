//! Where a copy of a document goes, and under which name (Swift: `NSSavePanel` in +DocumentSaving).

use crate::{
    state::{Answer, use_app},
    widgets::Dialog,
};
use leptos::{ev, prelude::*};
use model::file::{all_folders, file_name, parent_of};

#[component]
pub fn SaveAs(
    /// The document as it is now.
    path: String,
    #[prop(optional_no_strip)] text: Option<&'static str>,
    /// The folder and the name.
    chosen: Answer<(String, String)>,
) -> impl IntoView {
    let app = use_app();
    let top = untrack(|| app.top_folder());
    let mut folders = app.tree.with_untracked(|tree| all_folders(tree));
    folders.insert(0, top.clone());
    // The document may come from outside, or from a folder that is gone.
    let here = parent_of(&path).to_owned();
    let start = if folders.contains(&here) { here } else { top.clone() };
    let folder = RwSignal::new(start.clone());
    let name = RwSignal::new(file_name(&path).to_owned());
    let submit = move |event: ev::SubmitEvent| {
        event.prevent_default();
        let name = name.with_untracked(|name| name.trim().to_owned());
        if !name.is_empty() {
            app.close_overlay();
            chosen((folder.get_untracked(), name));
        }
    };
    let root = untrack(|| app.home()).map_or_else(|| "Workspace".to_owned(), |home| home.name);
    let options = folders.into_iter().map(move |path| {
        let label = if path == top { root.clone() } else { path.clone() };
        let is_start = path == start;
        view! { <option value=path selected=is_start>{label}</option> }
    });
    view! {
        <Dialog label="Save As" class="small save-as" close=move |()| app.close_overlay()>
            <form on:submit=submit>
                <label>
                    <span>"Save As:"</span>
                    <input
                        type="text"
                        autocomplete="off"
                        autofocus
                        spellcheck="false"
                        prop:value=name
                        on:input=move |event| name.set(event_target_value(&event))
                    />
                </label>
                <label>
                    <span>"Where:"</span>
                    <select on:change=move |event| folder.set(event_target_value(&event))>{options.collect_view()}</select>
                </label>
                {text.map(|text| view! { <p class="save-as-text">{text}</p> })}
                <div class="dialog-buttons">
                    <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                    <button type="submit" class="primary" disabled=move || name.with(|name| name.trim().is_empty())>"Save"</button>
                </div>
            </form>
        </Dialog>
    }
}
