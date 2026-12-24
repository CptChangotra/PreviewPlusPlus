//! Says so when a note cannot be saved or read (Swift: paneContentView in WorkspaceWindowView+Documents).

use super::document::{NoteDocument, Status};
use crate::widgets::{Glyph, Icon, Unavailable};
use leptos::prelude::*;
use model::file::file_name;

#[component]
pub fn Problems(document: NoteDocument) -> impl IntoView {
    move || match document.status.get() {
        Status::Stuck(trouble) => Some(
            view! {
                <div class="floating-bar document-problem" role="alert">
                    <Icon glyph=Glyph::Warning />
                    <span>{trouble.text}</span>
                    {trouble.needs_choice.then(|| view! {
                        <button type="button" on:click=move |_| document.reload()>"Reload"</button>
                        <button type="button" on:click=move |_| document.overwrite()>"Overwrite"</button>
                    })}
                    <button type="button" on:click=move |_| document.save_as()>"Recover to New File…"</button>
                </div>
            }
            .into_any(),
        ),
        Status::Unreadable(problem) => {
            let title = format!("Could Not Open {}", document.path.with(|path| file_name(path).to_owned()));
            Some(
                view! {
                    <Unavailable glyph=Glyph::Warning title text=problem>
                        <button type="button" on:click=move |_| document.load()>"Try Again"</button>
                    </Unavailable>
                }
                .into_any(),
            )
        }
        _ => None,
    }
}
