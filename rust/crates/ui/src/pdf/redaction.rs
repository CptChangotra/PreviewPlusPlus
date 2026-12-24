//! Removing parts of a PDF for good, in a copy.

use super::viewer::Viewer;
use leptos::{prelude::*, task::spawn_local};
use model::pdf::RedactionRequest;

#[component]
pub fn RedactionBar(viewer: Viewer) -> impl IntoView {
    let count = Memo::new(move |_| viewer.marks.with(Vec::len));
    let is_saving = RwSignal::new(false);
    let save = move |_| {
        let Some(info) = viewer.document.info.get_untracked() else { return };
        let request = RedactionRequest { base: info.version, marks: viewer.marks.get_untracked() };
        let path = viewer.document.path.get_untracked();
        is_saving.set(true);
        let hold = viewer.app.hold("A redacted copy is still being made.");
        spawn_local(async move {
            let _hold = hold;
            let result = viewer.document.project.redact(&path, &request).await;
            is_saving.set(false);
            match result {
                Ok(copy) => {
                    viewer.marks.set(Vec::new());
                    viewer.app.refresh_tree().await;
                    viewer.app.open(&copy.path.unwrap_or_default());
                    viewer.app.tell("This is the redacted copy. The original has not been changed.");
                }
                Err(error) => viewer.app.report(error),
            }
        });
    };
    view! {
        <Show when=move || { count.get() > 0 }>
            <div class="redaction-bar">
                <p>
                    <strong>{move || if count.get() == 1 { "1 area".to_owned() } else { format!("{} areas", count.get()) }}</strong>
                    " will be removed, including the text underneath."
                </p>
                <button type="button" on:click=move |_| viewer.marks.update(|marks| marks.truncate(marks.len().saturating_sub(1)))>"Undo last"</button>
                <button type="button" on:click=move |_| viewer.marks.set(Vec::new())>"Discard"</button>
                <button type="button" class="primary" disabled=is_saving on:click=save>"Save redacted copy"</button>
            </div>
        </Show>
    }
}
