//! "NORMAL", so that nobody wonders why nothing is written.
//!
//! Swift: VimModePill in MarkdownChrome.swift

use crate::notes::editor::Editor;
use leptos::prelude::*;
use vim::Mode;

/// Within the status bar of a note.
#[component]
pub fn ModeName(editor: Editor) -> impl IntoView {
    let title = Memo::new(move |_| editor.vim_mode().map(Mode::title));
    move || title.get().map(|title| view! { <strong class="vim-mode">{title}</strong> })
}

/// For other text files, which have no status bar.
#[component]
pub fn ModePill(editor: Editor) -> impl IntoView {
    view! {
        <Show when=move || editor.has_vim()>
            <div class="pill status-pill end"><ModeName editor /></div>
        </Show>
    }
}
