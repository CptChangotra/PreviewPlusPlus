//! How large the pages are.

use super::{Viewer, start_of_pages};
use crate::pdf::geometry::layout::{Layout, NATURAL_SCALE};
use leptos::prelude::*;
use model::session::Zoom;

impl Viewer {
    /// A document that has just been opened gets the zoom from the settings.
    pub(super) fn choose_zoom(self) {
        Effect::new(move || {
            let (page, is_new) = self.view.with(|view| (view.page, view.zoom.is_none()));
            let size = self.document.info.with(|info| info.as_ref().and_then(|info| info.pages.get(page).copied()));
            if let (true, Some(size)) = (is_new, size) {
                let zoom = self.app.settings.with_untracked(|settings| {
                    let views = &settings.views;
                    if size.width > size.height { views.landscape_zoom } else { views.portrait_zoom }
                });
                self.set_zoom(zoom.zoom());
            }
        });
    }

    pub fn zoom_factor(self) -> f64 {
        self.layout.with(|layout| layout.scale) / NATURAL_SCALE
    }

    /// Changes the zoom by a share of the page's own size, but never past a zoom that fits.
    pub fn zoom_by(self, by: f64) {
        let current = untrack(|| self.zoom_factor());
        let (layout, page) = self.view.with_untracked(|view| (view.pdf_layout, view.page));
        let fits = self.document.info.with_untracked(|info| {
            let pages = info.as_ref().map(|info| info.pages.as_slice()).unwrap_or_default();
            [Zoom::FitWidth, Zoom::FitPage].map(|zoom| {
                (
                    zoom,
                    Layout::new(pages, layout, zoom, self.size.get_untracked(), start_of_pages(self.app), page).scale
                        / NATURAL_SCALE,
                )
            })
        });
        self.set_zoom(Zoom::step(current, by, &fits));
    }

    pub fn set_zoom(self, zoom: Zoom) {
        self.app.update_view(self.pane, |view| view.zoom = Some(zoom));
    }
}
