//! A folder of the server, for when there is no native dialog.

use super::new_workspace::FolderBrowser;
use crate::{
    state::{Answer, use_app},
    widgets::Dialog,
};
use leptos::prelude::*;

#[component]
pub fn PickFolder(title: String, chosen: Answer<String>) -> impl IntoView {
    let app = use_app();
    let folder = RwSignal::new(None::<String>);
    let choose = move |_| {
        app.close_overlay();
        folder.get_untracked().into_iter().for_each(|folder| chosen(folder));
    };
    view! {
        <Dialog label="Choose a Folder" class="small" close=move |()| app.close_overlay()>
            <h2>{title}</h2>
            <FolderBrowser folder />
            <div class="dialog-buttons">
                <button type="button" on:click=move |_| app.close_overlay()>"Cancel"</button>
                <button type="button" class="primary" disabled=move || folder.with(Option::is_none) on:click=choose>"Choose Folder"</button>
            </div>
        </Dialog>
    }
}
