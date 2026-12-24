//! Picking annotations up and carrying them over the pages.

use super::{Gesture, Spot};
use crate::pdf::{
    geometry::snapping::{Guides, snap},
    tools::Tool,
    viewer::{Draft, Motion, Viewer},
};
use leptos::prelude::*;
use model::pdf::{Annotation, AnnotationShape, PdfEdit, Rect};

/// How far the pointer has to go until a click becomes a drag, in pixels.
const START: f64 = 3.0;
/// How near an edge has to be to pull something towards it, in pixels.
const PULL: f64 = 6.0;
/// Half the side of the handle of a figure, in pixels.
const HANDLE: f64 = 4.0;

#[derive(Clone)]
pub struct Move {
    annotation: Annotation,
    /// From the upper left corner of the annotation to the pointer.
    grab: (f64, f64),
    from: (f64, f64),
    is_moving: bool,
}

impl Viewer {
    /// The handle at the end of a selected figure. Lines get another direction with it.
    pub(super) fn figure_end(self, annotation: &Annotation) -> Option<Rect> {
        let AnnotationShape::Figure { end, .. } = annotation.shape else { return None };
        let size = 2.0 * self.layout.with(|layout| HANDLE / layout.scale.max(0.01));
        let area = Rect { x: 0.0, y: 0.0, width: size, height: size };
        self.is_selected(&annotation.id).then(|| area.centered_at(end))
    }

    pub fn can_move(self, annotation: &Annotation) -> bool {
        annotation.shape.is_movable() && !self.document.is_locked()
    }

    /// A click beside what is selected lets go of it. If the tool in hand would put a new one of its
    /// kind there, the click does nothing else.
    pub(super) fn only_lets_go(self, hit: Option<&Annotation>, is_on_page: bool) -> bool {
        let Some(selected) = untrack(|| self.selected_annotation()) else { return false };
        let kind_of = |shape: &AnnotationShape| match shape {
            AnnotationShape::TextBox { .. } => Some(Tool::TextBox),
            AnnotationShape::Note { .. } => Some(Tool::Note),
            _ => None,
        };
        let (tool, kind) = (self.tool.get_untracked(), kind_of(&selected.shape));
        if hit.is_some_and(|hit| kind.is_some() && kind_of(&hit.shape) == kind) && (tool.is_none() || tool == kind) {
            return false;
        }
        self.selected.update(Vec::clear);
        let is_free = hit.is_none_or(|hit| !hit.shape.is_movable());
        is_free && is_on_page && tool.is_some() && tool == kind
    }

    pub(super) fn pick_up(self, annotation: Annotation, spot: Spot) -> Gesture {
        let end = untrack(|| self.figure_end(&annotation));
        self.select_only(annotation.id.clone());
        if end.is_some_and(|end| end.expanded(self.points(3.0)).contains(spot.point)) {
            return Gesture::Reshape { annotation };
        }
        let bounds = annotation.bounds;
        let grab = (spot.point.x - bounds.x, spot.point.y - bounds.y);
        Gesture::Move(Box::new(Move { annotation, grab, from: spot.position, is_moving: false }))
    }

    pub(super) fn move_to(self, motion: &mut Move, position: (f64, f64), is_free: bool) {
        let is_far = (position.0 - motion.from.0).hypot(position.1 - motion.from.1) >= START;
        if is_far && !motion.is_moving {
            motion.is_moving = true;
            self.motion.set(Some(Motion::Move));
        }
        let nearest = self.layout.with_untracked(|layout| layout.nearest(position.0, position.1));
        let Some((page, _)) = nearest.filter(|_| motion.is_moving) else { return };
        let Some(size) = untrack(|| self.document.page_size(page)) else { return };
        let point = self.layout.with_untracked(|layout| layout.point_on(page, position.0, position.1));
        let annotation = &motion.annotation;
        let bounds = annotation.bounds;
        let wanted = Rect { x: point.x - motion.grab.0, y: point.y - motion.grab.1, ..bounds };
        if let AnnotationShape::Picture { place, .. } = &annotation.shape {
            let mut place = *place;
            place.rect.x += wanted.x - bounds.x;
            place.rect.y += wanted.y - bounds.y;
            return self.show_picture(annotation, page, place.within(size));
        }
        let (area, guides) = if is_free {
            (wanted.within(size.0, size.1), Guides::default())
        } else {
            let others = self.document.annotations.with_untracked(|all| {
                let there = all.iter().filter(|other| other.page == page && other.id != annotation.id);
                there.map(|other| other.bounds).collect::<Vec<_>>()
            });
            snap(wanted, page, size, &others, self.points(PULL))
        };
        self.guides.set((guides.x.is_some() || guides.y.is_some()).then_some(guides));
        let shape = annotation.shape.moved(area.x - bounds.x, area.y - bounds.y);
        self.drafts.set(vec![Draft { page, shape, ..Draft::of(annotation) }]);
    }

    /// Saves what was dragged, reshaped or restyled, all in one step.
    pub fn keep_drafts(self) {
        let drafts = self.drafts.try_update(std::mem::take).unwrap_or_default();
        let changed = drafts.into_iter().filter_map(|Draft { id, page, color, shape }| {
            let id = id?;
            let before = untrack(|| self.document.annotation(&id))?;
            let is_new = before.page != page || before.shape != shape;
            is_new.then_some(PdfEdit::UpdateAnnotation { id, page, color, shape })
        });
        self.save_all(changed.collect());
    }

    pub(in crate::pdf) fn save_all(self, mut edits: Vec<PdfEdit>) {
        match edits.len() {
            0 => {}
            1 => self.document.edit(edits.remove(0)),
            _ => self.document.edit(PdfEdit::Several { edits }),
        }
    }
}
