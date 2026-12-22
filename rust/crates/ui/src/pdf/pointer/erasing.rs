//! Rubbing out parts of drawings.

use crate::pdf::{eraser::erase, viewer::Viewer};
use leptos::prelude::*;
use model::pdf::{Annotation, AnnotationShape, PdfEdit, Point};
use std::collections::BTreeMap;

const ERASER_RADIUS: f64 = 6.0;

impl Viewer {
    pub(super) fn rub(self, page: usize, from: Point, to: Point, drawings: &mut BTreeMap<String, Vec<Vec<Point>>>) {
        let known: Vec<(String, Vec<Vec<Point>>)> = self.document.annotations.with_untracked(|all| {
            let on_page = all.iter().filter(|annotation| annotation.page == page);
            on_page
                .filter_map(|annotation| match &annotation.shape {
                    AnnotationShape::Ink { strokes, .. } => Some((annotation.id.clone(), strokes.clone())),
                    _ => None,
                })
                .collect()
        });
        for (id, original) in known {
            let strokes = drawings.get(&id).unwrap_or(&original);
            if let Some(left) = erase(strokes, from, to, ERASER_RADIUS) {
                drawings.insert(id, left);
            }
        }
    }

    pub(super) fn finish_erasing(self, drawings: BTreeMap<String, Vec<Vec<Point>>>) {
        let (gone, changed): (Vec<_>, Vec<_>) = drawings.into_iter().partition(|(_, strokes)| strokes.is_empty());
        if !gone.is_empty() {
            self.document.edit(PdfEdit::RemoveAnnotations { ids: gone.into_iter().map(|(id, _)| id).collect() });
        }
        for (id, strokes) in changed {
            let known = self.document.annotations.with_untracked(|all| all.iter().find(|a| a.id == id).cloned());
            if let Some(Annotation { color, shape: AnnotationShape::Ink { width, .. }, .. }) = known {
                self.document.edit(PdfEdit::UpdateAnnotation {
                    id,
                    color,
                    shape: AnnotationShape::Ink { strokes, width },
                });
            }
        }
    }
}
