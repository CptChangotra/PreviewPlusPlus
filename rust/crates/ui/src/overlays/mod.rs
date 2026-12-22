//! Dialogs and palettes.

mod new_workspace;
mod palette;
mod pick_file;
mod prompt;
mod quick_open;
mod search;
mod settings;
mod shortcuts;
mod signature;

pub use signature::SIGNATURE_ASPECT;

use crate::state::{Overlay, use_app};
use leptos::prelude::*;

#[component]
pub fn Overlays() -> impl IntoView {
    let app = use_app();
    move || {
        app.overlay.get().map(|overlay| match overlay {
            Overlay::QuickOpen => view! { <quick_open::QuickOpen /> }.into_any(),
            Overlay::Search => view! { <search::Search /> }.into_any(),
            Overlay::Settings => view! { <settings::SettingsDialog /> }.into_any(),
            Overlay::Shortcuts => view! { <shortcuts::Shortcuts /> }.into_any(),
            Overlay::NewWorkspace => view! { <new_workspace::NewWorkspaceDialog /> }.into_any(),
            Overlay::PickFile { kind, chosen } => view! { <pick_file::PickFile kind chosen /> }.into_any(),
            Overlay::Signature(done) => view! { <signature::SignaturePad done /> }.into_any(),
            Overlay::Prompt(prompt) => view! { <prompt::PromptDialog prompt /> }.into_any(),
            Overlay::Question(question) => view! { <prompt::QuestionDialog question /> }.into_any(),
        })
    }
}
