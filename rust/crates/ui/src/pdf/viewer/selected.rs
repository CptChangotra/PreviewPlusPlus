//! What the reader has picked.

use super::{Draft, Viewer};
use crate::pdf::geometry::selection::{SelectedPage, selected};
use leptos::prelude::*;
use model::pdf::{Annotation, AnnotationShape};

impl Viewer {
    /// The selected words, by page.
    pub fn selected_text(self) -> Vec<SelectedPage> {
        let Some(selection) = self.selection.get() else { return Vec::new() };
        self.document.texts.with(|texts| selected(texts, selection))
    }

    /// All selected annotations, the latest last.
    pub fn selected_annotations(self) -> Vec<Annotation> {
        self.selected.with(|ids| ids.iter().filter_map(|id| self.document.annotation(id)).collect())
    }

    /// The one that was selected last.
    pub fn selected_annotation(self) -> Option<Annotation> {
        self.selected.with(|ids| self.document.annotation(ids.last()?))
    }

    pub fn is_selected(self, id: &str) -> bool {
        self.selected.with(|ids| ids.iter().any(|known| known == id))
    }

    pub fn toggle_selected(self, id: &str) {
        // Only text boxes can be more than one.
        let is_box = |id: &String| {
            untrack(|| self.document.annotation(id))
                .is_some_and(|annotation| matches!(annotation.shape, AnnotationShape::TextBox { .. }))
        };
        self.selected.update(|ids| {
            ids.retain(is_box);
            match ids.iter().position(|known| known == id) {
                Some(at) => drop(ids.remove(at)),
                None => ids.push(id.to_owned()),
            }
        });
    }

    /// Goes on with a click that selected nothing else.
    pub fn select_only(self, id: String) {
        self.selection.set(None);
        self.selected.set(vec![id]);
    }

    pub fn selected_picture(self) -> Option<Annotation> {
        self.selected_annotation().filter(|annotation| matches!(annotation.shape, AnnotationShape::Picture { .. }))
    }

    /// The selected text boxes, with the changes that are being tried out.
    pub fn selected_boxes(self) -> Vec<Draft> {
        let boxes = self.selected_annotations().into_iter();
        boxes
            .filter(|annotation| matches!(annotation.shape, AnnotationShape::TextBox { .. }))
            .map(|annotation| {
                let changed = self
                    .drafts
                    .with(|drafts| drafts.iter().find(|draft| draft.id.as_ref() == Some(&annotation.id)).cloned());
                changed.unwrap_or_else(|| Draft::of(&annotation))
            })
            .collect()
    }
}
