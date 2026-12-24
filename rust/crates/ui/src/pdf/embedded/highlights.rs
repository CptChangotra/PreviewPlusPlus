//! Marks that are only seen in the note, until they are written into the file.

use super::state::Embedded;
use leptos::{prelude::*, task::spawn_local};
use model::pdf::{AnnotationShape, InkColor, MarkupStyle, PdfEdit, PdfEditRequest};
use uuid::Uuid;

impl Embedded {
    pub fn highlight_selection(self) {
        let pages = untrack(|| self.selected());
        self.highlights.update(|highlights| highlights.extend(pages));
        self.selection.set(None);
    }

    pub fn write_highlights(self) {
        let Some(base) = self.info.with_untracked(|info| info.as_ref().map(|info| info.version.clone())) else {
            return;
        };
        let edits = self.highlights.get_untracked().into_iter().map(|marked| PdfEdit::AddAnnotation {
            id: format!("ppp-{}", Uuid::new_v4()),
            page: marked.page,
            color: InkColor::Yellow,
            shape: AnnotationShape::Markup { style: MarkupStyle::Highlight, lines: marked.lines, text: marked.text },
        });
        let request = PdfEditRequest { base, edit: PdfEdit::Several { edits: edits.collect() } };
        let path = self.path.get_value();
        spawn_local(async move {
            match self.project.edit_pdf(&path, &request).await {
                Ok(info) => {
                    self.highlights.try_set(Vec::new());
                    self.info.try_set(Some(info));
                }
                Err(error) => self.app.report(error),
            }
        });
    }
}
