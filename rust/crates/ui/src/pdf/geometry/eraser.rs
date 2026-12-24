//! Rubbing out parts of a drawing.

use model::pdf::Point;

/// Whether the eraser came close to a line on its way from `from` to `to`.
pub fn is_touched(strokes: &[Vec<Point>], from: Point, to: Point, reach: f64) -> bool {
    rubbed(strokes, from, to, reach).is_some()
}

/// What is left of `strokes` after the eraser moved from `from` to `to`. `None` if it touched nothing.
pub fn rubbed(strokes: &[Vec<Point>], from: Point, to: Point, radius: f64) -> Option<Vec<Vec<Point>>> {
    let is_erased = |point: &Point| distance_to_segment(*point, from, to) <= radius;
    let mut left = Vec::new();
    let mut touched = false;
    for stroke in strokes {
        // Points can be far apart, so the line between them is tested as well.
        let dense = with_points_between(stroke, radius / 2.0);
        if !dense.iter().any(is_erased) {
            left.push(stroke.clone());
            continue;
        }
        touched = true;
        let pieces = dense.split(is_erased).filter(|piece| piece.len() > 1);
        left.extend(pieces.map(<[Point]>::to_vec));
    }
    touched.then_some(left)
}

fn with_points_between(stroke: &[Point], spacing: f64) -> Vec<Point> {
    let mut dense = Vec::with_capacity(stroke.len());
    for pair in stroke.windows(2) {
        let [a, b] = [pair[0], pair[1]];
        let steps = ((b.x - a.x).hypot(b.y - a.y) / spacing).ceil().max(1.0);
        dense.extend((0..steps as usize).map(|step| {
            let t = step as f64 / steps;
            Point { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t }
        }));
    }
    dense.extend(stroke.last());
    dense
}

fn distance_to_segment(point: Point, a: Point, b: Point) -> f64 {
    let (dx, dy) = (b.x - a.x, b.y - a.y);
    let length = dx * dx + dy * dy;
    let t = if length == 0.0 { 0.0 } else { (((point.x - a.x) * dx + (point.y - a.y) * dy) / length).clamp(0.0, 1.0) };
    (point.x - a.x - t * dx).hypot(point.y - a.y - t * dy)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(x: f64, y: f64) -> Point {
        Point { x, y }
    }

    #[test]
    fn cuts_a_line_in_two() {
        let line = vec![vec![p(0.0, 0.0), p(100.0, 0.0)]];
        let left = rubbed(&line, p(50.0, -10.0), p(50.0, 10.0), 4.0).unwrap();
        assert_eq!(left.len(), 2);
        assert!(left[0].iter().all(|point| point.x < 46.0) && left[1].iter().all(|point| point.x > 54.0));
    }

    #[test]
    fn notices_a_line_between_distant_points() {
        let strokes = vec![vec![p(0.0, 0.0), p(100.0, 0.0)]];
        assert!(is_touched(&strokes, p(50.0, 3.0), p(50.0, 3.0), 4.0));
        assert!(!is_touched(&strokes, p(0.0, 20.0), p(100.0, 20.0), 4.0));
    }

    #[test]
    fn leaves_distant_strokes_exactly_as_they_were() {
        let strokes = vec![vec![p(0.0, 0.0), p(100.0, 0.0)], vec![p(0.0, 50.0), p(100.0, 50.0)]];
        assert_eq!(rubbed(&strokes, p(0.0, 20.0), p(100.0, 20.0), 4.0), None);
        let left = rubbed(&strokes, p(-5.0, 0.0), p(105.0, 0.0), 4.0).unwrap();
        assert_eq!(left, [strokes[1].clone()]);
    }
}
