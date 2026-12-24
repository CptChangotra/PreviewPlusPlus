//! Rubbing out drawings: all of one, or the parts the eraser touches (Swift: InteractivePDFView+Eraser.swift).

use crate::pdf::{
    geometry::eraser::{is_touched, rubbed},
    viewer::{Draft, Viewer},
};
use leptos::prelude::*;
use model::{
    pdf::{Annotation, AnnotationShape, PdfEdit, Point},
    settings::EraserMode,
};
use std::collections::BTreeMap;

/// How close to a line counts as touching it, in pixels.
const REACH: f64 = 6.0;

type Lines = Vec<Vec<Point>>;

/// What an eraser has done so far.
#[derive(Clone)]
pub struct Erased {
    pub page: usize,
    last: Point,
    /// What is left of the drawings it touched, by their ids.
    left: BTreeMap<String, Lines>,
}

impl Viewer {
    /// Alt swaps the two ways of erasing.
    pub(super) fn eraser_mode(self, is_swapped: bool) -> EraserMode {
        let mode = self.app.settings.with_untracked(|settings| settings.eraser_mode);
        if is_swapped { mode.other() } else { mode }
    }

    /// The drawings of a page, the topmost first.
    fn drawings(self, page: usize) -> Vec<(Annotation, Lines, f64)> {
        self.document.annotations.with_untracked(|all| {
            let there = all.iter().rev().filter(|annotation| annotation.page == page);
            there
                .filter_map(|annotation| match &annotation.shape {
                    AnnotationShape::Ink { strokes, width } => Some((annotation.clone(), strokes.clone(), *width)),
                    _ => None,
                })
                .collect()
        })
    }

    /// The topmost drawing that a click would remove.
    pub(super) fn drawing_at(self, page: usize, point: Point) -> Option<String> {
        let reach = self.points(REACH);
        let mut drawings = self.drawings(page).into_iter();
        drawings.find(|(_, lines, width)| is_touched(lines, point, point, width / 2.0 + reach)).map(|(a, ..)| a.id)
    }

    /// A click takes only the drawing on top.
    pub(super) fn begin_erasing(self, page: usize, point: Point, is_swapped: bool) -> Erased {
        let mut erased = Erased { page, last: point, left: BTreeMap::new() };
        if self.eraser_mode(is_swapped) == EraserMode::Stroke {
            erased.left.extend(self.drawing_at(page, point).map(|id| (id, Vec::new())));
            self.show_erased(&erased);
        } else {
            self.erase_to(&mut erased, point, is_swapped);
        }
        erased
    }

    pub(super) fn erase_to(self, erased: &mut Erased, to: Point, is_swapped: bool) {
        let (mode, from) = (self.eraser_mode(is_swapped), erased.last);
        let size = self.app.settings.with_untracked(|settings| settings.eraser_size);
        erased.last = to;
        for (annotation, lines, width) in self.drawings(erased.page) {
            let lines = erased.left.get(&annotation.id).unwrap_or(&lines);
            let left = match mode {
                EraserMode::Stroke => is_touched(lines, from, to, width / 2.0 + self.points(REACH)).then(Vec::new),
                EraserMode::Partial => rubbed(lines, from, to, (width + self.points(size)) / 2.0),
            };
            if let Some(left) = left {
                erased.left.insert(annotation.id, left);
            }
        }
        self.show_erased(erased);
    }

    fn show_erased(self, erased: &Erased) {
        let known = self.drawings(erased.page).into_iter();
        let changed = known.filter_map(|(annotation, _, width)| {
            let strokes = erased.left.get(&annotation.id)?.clone();
            Some(Draft { shape: AnnotationShape::Ink { strokes, width }, ..Draft::of(&annotation) })
        });
        self.drafts.set(changed.collect());
    }

    /// One pull of the eraser is one step to undo. Pieces of a line become drawings of their own.
    pub(super) fn finish_erasing(self, erased: Erased) {
        self.drafts.update(Vec::clear);
        let mut gone = Vec::new();
        let mut edits = Vec::new();
        for (annotation, _, width) in self.drawings(erased.page) {
            let Some(pieces) = erased.left.get(&annotation.id) else { continue };
            let Annotation { id, page, color, .. } = annotation;
            let shape = |piece: &Vec<Point>| AnnotationShape::Ink { strokes: vec![piece.clone()], width };
            match pieces.split_first() {
                None => gone.push(id),
                Some((first, others)) => {
                    edits.push(PdfEdit::UpdateAnnotation { id, page, color, shape: shape(first) });
                    edits.extend(others.iter().map(|piece| Self::adding(Draft::new(page, color, shape(piece)))));
                }
            }
        }
        if !gone.is_empty() {
            edits.push(PdfEdit::RemoveAnnotations { ids: gone });
        }
        self.save_all(edits);
    }
}
