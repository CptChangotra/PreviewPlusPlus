//! Removing parts of a PDF for good, in a copy (Swift: WorkspaceSessionController+PDFRedaction.swift).

use super::{actions::WHAT_IS_LEFT, tools::Tool, viewer::Viewer};
use crate::widgets::{Glyph, Icon};
use leptos::prelude::*;
use model::pdf::PdfExport;

impl Viewer {
    pub fn export_redacted(self) {
        let marks = self.marks.get_untracked();
        if !marks.is_empty() && !self.is_redacting.get_untracked() {
            self.export(PdfExport::Redacted(marks));
        }
    }
}

#[component]
pub fn RedactionBar(viewer: Viewer) -> impl IntoView {
    let count = Memo::new(move |_| viewer.marks.with(Vec::len));
    let is_open = move || count.get() > 0 || viewer.tool.get() == Some(Tool::Redact);
    let start = || {
        view! {
            <Icon glyph=Glyph::Redact />
            <span>"Drag over the content to redact"</span>
        }
    };
    let marked = move || {
        view! {
            <span>{move || format!("Marked areas: {}", count.get())}</span>
            <button type="button" on:click=move |_| viewer.marks.update(|marks| { marks.pop(); })>"Undo Mark"</button>
            <button type="button" on:click=move |_| viewer.marks.set(Vec::new())>"Clear Marks"</button>
        }
    };
    view! {
        <Show when=is_open>
            <div class="floating-bar">
                <Show when=move || count.get() != 0 fallback=start>
                    {marked()}
                </Show>
                <button
                    type="button"
                    title=WHAT_IS_LEFT
                    disabled=move || count.get() == 0 || viewer.is_redacting.get()
                    on:click=move |_| viewer.export_redacted()
                >
                    "Export Redacted Copy…"
                </button>
            </div>
        </Show>
    }
}
