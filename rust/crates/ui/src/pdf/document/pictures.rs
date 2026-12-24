//! Addresses of the pictures of pages, and what those do not show yet.

use super::PdfDocument;
use leptos::prelude::*;
use model::pdf::{Annotation, AnnotationShape, PdfEdit};

impl PdfDocument {
    /// Where the picture of a page is. `moving` are annotations that the window draws itself right now.
    pub fn page_address(self, page: usize, scale: f64, is_dark: bool, moving: &[String]) -> Option<String> {
        let version = self.info.with(|info| info.as_ref().map(|info| info.version.clone()))?;
        let changed = self.changes.with(|changes| {
            changes.iter().filter(|change| !change.is_saved).map(|change| change.id.clone()).collect::<Vec<_>>()
        });
        let missing = self.saved.with(|saved| {
            let on_page = saved.iter().filter(|annotation| annotation.page == page).map(|annotation| &annotation.id);
            on_page.filter(|id| changed.contains(id) || moving.contains(id)).cloned().collect::<Vec<_>>()
        });
        Some(self.path.with(|path| self.project.page_url(path, page, scale, is_dark, &version, &missing)))
    }

    /// Changed annotations that the picture of this page lacks.
    pub fn undrawn(self, page: usize) -> Vec<Annotation> {
        self.changes.with(|changes| {
            let there = changes.iter().filter_map(|change| change.now.as_ref());
            there.filter(|annotation| annotation.page == page).cloned().collect()
        })
    }

    /// The picture of a page has arrived, with everything saved so far in it.
    pub fn page_drawn(self, page: usize) {
        let is_done = |annotation: &Option<Annotation>| annotation.as_ref().is_none_or(|now| now.page == page);
        if self.changes.with_untracked(|changes| changes.iter().any(|c| c.is_saved && is_done(&c.now))) {
            self.changes.update(|changes| changes.retain(|change| !change.is_saved || !is_done(&change.now)));
        }
    }

    /// The whole picture of an annotation that is one, however much of it shows.
    pub fn picture_address(self, id: &str) -> Option<String> {
        let added = self.added_pictures.with_value(|pictures| pictures.get(id).cloned());
        added.or_else(|| {
            let version = self.info.with(|info| info.as_ref().map(|info| info.version.clone()))?;
            Some(self.path.with(|path| self.project.picture_url(path, id, &version)))
        })
    }

    pub(super) fn remember_pictures(self, edit: &PdfEdit) {
        for part in edit.parts() {
            if let PdfEdit::AddAnnotation { id, shape: AnnotationShape::Picture { png: Some(png), .. }, .. } = part {
                let address = format!("data:image/png;base64,{png}");
                self.added_pictures.update_value(|pictures| drop(pictures.insert(id.clone(), address)));
            }
        }
    }
}
