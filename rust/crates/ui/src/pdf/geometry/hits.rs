//! Whether a point touches an annotation.

use super::eraser::is_touched;
use model::pdf::{Annotation, AnnotationShape, Figure, Point, Rect};

/// Figures up to this size can be taken anywhere, larger ones only at their lines.
const SMALL: f64 = 44.0;

pub fn is_hit(annotation: &Annotation, point: Point) -> bool {
    let near = |by: f64| annotation.bounds.expanded(by).contains(point);
    match &annotation.shape {
        AnnotationShape::Markup { lines, .. } => lines.iter().any(|line| line.contains(point)),
        // The space around a drawing belongs to whatever is under it.
        AnnotationShape::Ink { strokes, width } => is_on_line(strokes, point, (width + 6.0).max(10.0) / 2.0),
        AnnotationShape::Figure { figure: Figure::Line | Figure::Arrow, start, end, width } => {
            is_on_line(&[vec![*start, *end]], point, (width + 5.0).max(8.0))
        }
        AnnotationShape::Figure { start, end, .. } => {
            let area = Rect::spanning(*start, *end);
            let is_inside = area.width.min(area.height) > SMALL && area.expanded(-8.0).contains(point);
            area.expanded(7.0).contains(point) && !is_inside
        }
        AnnotationShape::Picture { place, .. } => place.contains(point),
        AnnotationShape::Note { .. } | AnnotationShape::TextBox { .. } => near(4.0),
        AnnotationShape::Other { .. } => near(2.0),
    }
}

fn is_on_line(strokes: &[Vec<Point>], point: Point, reach: f64) -> bool {
    is_touched(strokes, point, point, reach)
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::pdf::InkColor;

    fn figure(figure: Figure, width: f64, height: f64) -> Annotation {
        let end = Point { x: 100.0 + width, y: 100.0 + height };
        let shape = AnnotationShape::Figure { figure, start: Point { x: 100.0, y: 100.0 }, end, width: 2.0 };
        Annotation { id: String::new(), page: 0, bounds: shape.bounds(), color: InkColor::Blue, shape }
    }

    #[test]
    fn large_figures_are_taken_at_their_lines() {
        let middle = |size: f64| Point { x: 100.0 + size / 2.0, y: 100.0 + size / 2.0 };
        assert!(!is_hit(&figure(Figure::Rectangle, 200.0, 200.0), middle(200.0)));
        assert!(is_hit(&figure(Figure::Rectangle, 200.0, 200.0), Point { x: 104.0, y: 180.0 }));
        assert!(is_hit(&figure(Figure::Ellipse, 40.0, 40.0), middle(40.0)));
        assert!(is_hit(&figure(Figure::Line, 200.0, 200.0), middle(200.0)));
        assert!(!is_hit(&figure(Figure::Arrow, 200.0, 200.0), Point { x: 280.0, y: 120.0 }));
    }
}
