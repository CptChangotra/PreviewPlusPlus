//! "112 words  624 characters  1 backlinks", in the lower right corner.
//!
//! Swift: MarkdownStatusView in MarkdownChrome.swift

use super::{editor::Editor, vim::ModeName, words::Count};
use crate::state::use_answers;
use leptos::prelude::*;

#[component]
pub fn WordPill(editor: Editor) -> impl IntoView {
    let document = editor.document;
    let all = Memo::new(move |_| document.text.with(|text| Count::of(text)));
    let selected = Memo::new(move |_| {
        // Follows the cursor, because the selection itself tells nobody that it changed.
        document.cursor.track();
        let range = editor.selection();
        document.text.with(|text| text.get(range).filter(|part| !part.is_empty()).map(Count::of_part))
    });
    let words = move || match (selected.get(), all.get().words) {
        (Some(part), total) => format!("{} of {total} words", part.words),
        (None, total) => format!("{total} words"),
    };
    let mentions =
        use_answers(move || Some(document.path.get()), |project, path| async move { project.backlinks(&path).await });
    view! {
        <div class="pill status-pill end" title=move || format!("{} min read", all.get().minutes())>
            <ModeName editor />
            <span>{words}</span>
            <Show when=move || selected.get().is_none()>
                <span>{move || format!("{} characters", all.get().characters)}</span>
            </Show>
            <span>{move || format!("{} backlinks", mentions.with(Vec::len))}</span>
        </div>
    }
}
