//! Dialogs and palettes.

mod new_document;
mod new_group;
mod new_workspace;
mod palette;
mod pick_file;
mod pick_folder;
mod question;
mod quick_open;
mod save_as;
mod search;
mod settings;
mod shortcuts;
mod signature;
mod slide_in;
mod switcher;

pub use switcher::TabSwitcher;

use crate::{
    print::PrintSheet,
    state::{Overlay, use_app},
};
use leptos::prelude::*;

#[component]
pub fn Overlays() -> impl IntoView {
    let app = use_app();
    move || {
        app.overlay.get().map(|overlay| match overlay {
            Overlay::QuickOpen { folder } => view! { <quick_open::QuickOpen folder /> }.into_any(),
            Overlay::Search { query } => view! { <search::Search start=query /> }.into_any(),
            Overlay::Settings => view! { <settings::SettingsDialog /> }.into_any(),
            Overlay::Shortcuts => view! { <shortcuts::Shortcuts /> }.into_any(),
            Overlay::NewWorkspace => view! { <new_workspace::NewWorkspaceDialog /> }.into_any(),
            Overlay::NewGroup => view! { <new_group::NewGroup /> }.into_any(),
            Overlay::PickFolder { title, chosen } => view! { <pick_folder::PickFolder title chosen /> }.into_any(),
            Overlay::NewDocument { pdf_in } => view! { <new_document::NewDocument pdf_in /> }.into_any(),
            Overlay::SlideIn(done) => view! { <slide_in::SlideIn done /> }.into_any(),
            Overlay::PickFile { kind, chosen } => view! { <pick_file::PickFile kind chosen /> }.into_any(),
            Overlay::SaveAs { path, text, chosen } => view! { <save_as::SaveAs path text chosen /> }.into_any(),
            Overlay::Print => match app.focused_note() {
                Some(editor) => view! { <PrintSheet editor /> }.into_any(),
                None => ().into_any(),
            },
            Overlay::Signature(done) => view! { <signature::SignaturePad done /> }.into_any(),
            Overlay::Question(question) => view! { <question::QuestionDialog question /> }.into_any(),
        })
    }
}
