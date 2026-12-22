//! What is shown when nothing is open.

use crate::{
    commands::Command,
    state::{Overlay, use_app},
};
use leptos::prelude::*;

#[component]
pub fn Welcome() -> impl IntoView {
    let app = use_app();
    let has_workspace = move || app.workspace.get().is_some();
    view! {
        <div class="welcome">
            <img src="/icon.png" alt="" width="88" height="88" />
            <Show
                when=has_workspace
                fallback=move || view! {
                    <h1>"Start with a folder"</h1>
                    <p>"Choose the folder that holds your PDFs, notes and books. They stay where they are."</p>
                    <button type="button" class="primary" on:click=move |_| app.show_overlay(Overlay::NewWorkspace)>
                        "Choose a folder"
                    </button>
                }
            >
                <h1>"Open something to read"</h1>
                <ul class="welcome-commands">
                    {[Command::QuickOpen, Command::Search, Command::NewNote, Command::Shortcuts]
                        .map(|command| view! {
                            <li>
                                <button type="button" on:click=move |_| command.run(app)>
                                    <span>{command.label()}</span>
                                    <kbd>{command.keys().label()}</kbd>
                                </button>
                            </li>
                        })
                        .collect_view()}
                </ul>
            </Show>
        </div>
    }
}
