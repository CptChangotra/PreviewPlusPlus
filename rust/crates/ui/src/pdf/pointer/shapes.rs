//! Where annotations can be grabbed, and what resizing does to them.

use crate::pdf::eraser::erase;
use model::pdf::{Annotation, AnnotationShape, Point, Rect};

/// Side length of the corner that resizes, in points.
const HANDLE: f64 = 9.0;

/// The rectangle a shape is drawn in, if it has one.
pub(super) fn area(shape: &AnnotationShape) -> Option<Rect> {
    match shape {
        AnnotationShape::TextBox { rect, .. } | AnnotationShape::Picture { rect, .. } => Some(*rect),
        AnnotationShape::Figure { start, end, .. } => Some(Rect::spanning(*start, *end)),
        _ => None,
    }
}

/// The corner that resizes a shape.
pub fn handle(shape: &AnnotationShape) -> Option<Rect> {
    let corner = match shape {
        AnnotationShape::TextBox { rect, .. } | AnnotationShape::Picture { rect, .. } => {
            Point { x: rect.right(), y: rect.bottom() }
        }
        AnnotationShape::Figure { end, .. } => *end,
        _ => return None,
    };
    Some(Rect { x: corner.x - HANDLE / 2.0, y: corner.y - HANDLE / 2.0, width: HANDLE, height: HANDLE })
}

pub(super) fn resized(shape: &AnnotationShape, to: Point) -> Option<AnnotationShape> {
    let mut shape = shape.clone();
    match &mut shape {
        AnnotationShape::TextBox { rect, .. } => {
            rect.width = (to.x - rect.x).max(30.0);
            rect.height = (to.y - rect.y).max(16.0);
        }
        AnnotationShape::Picture { rect, .. } => {
            // Pictures and signatures look wrong when stretched.
            let width = (to.x - rect.x).max(12.0);
            rect.height *= width / rect.width.max(1.0);
            rect.width = width;
        }
        AnnotationShape::Figure { end, .. } => *end = to,
        _ => return None,
    }
    Some(shape)
}

pub(super) fn is_hit(annotation: &Annotation, point: Point) -> bool {
    match &annotation.shape {
        AnnotationShape::Markup { lines, .. } => lines.iter().any(|line| line.contains(point)),
        // The space around a drawing belongs to whatever is under it.
        AnnotationShape::Ink { strokes, .. } => erase(strokes, point, point, 5.0).is_some(),
        _ => annotation.bounds.expanded(2.0).contains(point),
    }
}
