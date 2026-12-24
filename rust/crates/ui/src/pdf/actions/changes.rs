//! Adding, moving and removing annotations.

use crate::pdf::viewer::{Draft, Viewer};
use leptos::prelude::*;
use model::pdf::{AnnotationShape, InkColor, PdfEdit};
use uuid::Uuid;

impl Viewer {
    /// The edit that puts something new on a page.
    pub(in crate::pdf) fn adding(draft: Draft) -> PdfEdit {
        let Draft { id, page, color, shape } = draft;
        PdfEdit::AddAnnotation { id: id.unwrap_or_else(|| format!("ppp-{}", Uuid::new_v4())), page, color, shape }
    }

    /// Returns the name of what was added.
    pub fn add(self, draft: Draft) -> Option<String> {
        let edit = Self::adding(draft);
        let PdfEdit::AddAnnotation { id, .. } = &edit else { return None };
        let id = id.clone();
        self.document.edit(edit);
        Some(id)
    }

    pub(super) fn recolor_selected(self, color: InkColor) {
        let Some(annotation) = untrack(|| self.selected_annotation()) else { return };
        let has_color = matches!(
            annotation.shape,
            AnnotationShape::Markup { .. }
                | AnnotationShape::Ink { .. }
                | AnnotationShape::Figure { .. }
                | AnnotationShape::Note { .. }
        );
        if has_color && annotation.color != color && !self.document.is_locked() {
            let Draft { page, shape, .. } = Draft::of(&annotation);
            self.document.edit(PdfEdit::UpdateAnnotation { id: annotation.id, page, color, shape });
        }
    }

    pub fn delete_selected(self) {
        if self.document.is_locked() {
            return;
        }
        let ids = self.selected.try_update(std::mem::take).unwrap_or_default();
        if !ids.is_empty() {
            self.document.edit(PdfEdit::RemoveAnnotations { ids });
        }
    }

    pub fn delete(self, id: &str) {
        if !self.may_change() {
            return;
        }
        self.selected.update(|selected| selected.retain(|known| known != id));
        self.document.edit(PdfEdit::RemoveAnnotations { ids: vec![id.to_owned()] });
    }

    /// Moves the selected annotation with the arrow keys. Returns whether there is one.
    pub fn nudge(self, dx: f64, dy: f64) -> bool {
        let Some(annotation) = untrack(|| self.selected_annotation()) else { return false };
        if !annotation.shape.is_movable() || self.document.is_locked() {
            return false;
        }
        let Some((width, height)) = untrack(|| self.document.page_size(annotation.page)) else { return false };
        let mut draft = Draft::of(&annotation);
        draft.shape = match &draft.shape {
            AnnotationShape::Picture { .. } => draft.shape.moved(dx, dy),
            shape => {
                let bounds = annotation.bounds;
                let moved = model::pdf::Rect { x: bounds.x + dx, y: bounds.y + dy, ..bounds }.within(width, height);
                shape.moved(moved.x - bounds.x, moved.y - bounds.y)
            }
        };
        self.drafts.set(vec![draft]);
        self.keep_drafts();
        true
    }

    pub fn undo(self) {
        self.cancel_gesture();
        self.document.undo();
    }
}
