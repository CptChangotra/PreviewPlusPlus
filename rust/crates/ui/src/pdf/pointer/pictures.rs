//! Moving, resizing, turning and cropping pictures (Swift: InteractivePDFView+ImageObjects.swift).

use super::{Gesture, Spot};
use crate::pdf::viewer::{Draft, Motion, Viewer};
use leptos::prelude::*;
use model::pdf::{Annotation, AnnotationShape, Grip, Placement, Point};

/// How far from the middle of a handle it can be taken, in pixels.
const REACH: f64 = 9.0;
/// Length of the stem with the handle that turns a picture, in pixels.
pub const STEM: f64 = 24.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PictureHandle {
    Side(Grip),
    Turn,
}

impl PictureHandle {
    /// The handle at a point. `scale` is the number of pixels to a point of the page.
    fn at(place: Placement, point: Point, scale: f64, can_turn: bool) -> Option<Self> {
        let near = |at: Point| (at.x - point.x).hypot(at.y - point.y) * scale <= REACH;
        if can_turn && near(place.turning_grip(STEM / scale)) {
            return Some(Self::Turn);
        }
        Grip::ALL.into_iter().find(|grip| near(place.grip(*grip))).map(Self::Side)
    }

    /// Shift turns in steps and stretches, Alt keeps the middle where it is.
    pub fn dragged(self, before: Placement, to: Point, has_shift: bool, has_alt: bool) -> Placement {
        match self {
            Self::Side(grip) => before.resized(grip, to, has_shift, has_alt),
            Self::Turn => before.turned_towards(to, has_shift),
        }
    }
}

impl Viewer {
    /// `None` if the click has nothing to do with pictures.
    pub(super) fn begin_picture(self, spot: Spot) -> Option<Option<Gesture>> {
        if self.document.is_locked() {
            return None;
        }
        if let Some(cropping) = self.cropping.get_untracked() {
            return Some(self.begin_cropping(cropping.annotation.page, cropping.place, spot));
        }
        if let Some((annotation, handle)) = self.picture_handle_at(spot.page, spot.point) {
            let AnnotationShape::Picture { place, .. } = annotation.shape else { return None };
            self.motion.set((handle == PictureHandle::Turn).then_some(Motion::Turn));
            return Some(Some(Gesture::Handle { handle, annotation, before: place }));
        }
        let hit = self.annotation_at(spot.page, spot.point);
        if let Some(hit) = hit.filter(|hit| matches!(hit.shape, AnnotationShape::Picture { .. })) {
            return Some(Some(self.pick_up(hit, spot)));
        }
        let is_selected = untrack(|| self.selected_picture()).is_some();
        if is_selected {
            self.selected.update(Vec::clear);
        }
        None
    }

    pub(super) fn picture_handle_at(self, page: usize, point: Point) -> Option<(Annotation, PictureHandle)> {
        let annotation = untrack(|| self.selected_picture()).filter(|picture| picture.page == page)?;
        let AnnotationShape::Picture { place, .. } = annotation.shape else { return None };
        let scale = self.layout.with_untracked(|layout| layout.scale);
        Some((annotation, PictureHandle::at(place, point, scale, true)?))
    }

    /// Clicks beside the picture keep what is visible now.
    fn begin_cropping(self, page: usize, before: Placement, spot: Spot) -> Option<Gesture> {
        let (x, y) = spot.position;
        let (point, scale) = self.layout.with_untracked(|layout| (layout.point_on(page, x, y), layout.scale));
        let handle = PictureHandle::at(before, point, scale, false);
        if handle.is_none() && !before.contains(point) {
            self.finish_crop();
            return None;
        }
        Some(Gesture::Crop { handle, before, start: point })
    }

    pub(super) fn crop_to(
        self,
        handle: Option<PictureHandle>,
        before: Placement,
        start: Point,
        on: impl Fn(usize) -> Point,
    ) {
        self.cropping.update(|cropping| {
            let Some(cropping) = cropping else { return };
            let to = on(cropping.annotation.page);
            cropping.place = match handle {
                Some(PictureHandle::Side(grip)) => before.cropped(grip, to),
                _ => before.panned(start, to),
            };
        });
    }

    pub(super) fn show_picture(self, annotation: &Annotation, page: usize, place: Placement) {
        let shape = AnnotationShape::Picture { place, png: None };
        self.drafts.set(vec![Draft { page, shape, ..Draft::of(annotation) }]);
    }
}
