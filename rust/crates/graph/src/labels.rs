//! Finds room for a name beside its dot (Swift: GraphLabelPlacer).

use crate::Point;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub fn around(middle: Point, width: f64, height: f64) -> Self {
        Self { left: middle.x - width / 2.0, top: middle.y - height / 2.0, width, height }
    }

    pub fn middle(self) -> Point {
        Point::new(self.left + self.width / 2.0, self.top + self.height / 2.0)
    }

    /// How much of it another one covers.
    fn covered_by(self, other: Self) -> f64 {
        let width = (self.left + self.width).min(other.left + other.width) - self.left.max(other.left);
        let height = (self.top + self.height).min(other.top + other.height) - self.top.max(other.top);
        width.max(0.0) * height.max(0.0)
    }
}

/// Below, above, right or left of the dot, wherever nothing is `taken` yet. If `must_fit`, it may
/// cover others when there is no free room, and takes the place where it covers the least.
pub fn place_label(dot: Point, radius: f64, size: (f64, f64), taken: &[Rect], must_fit: bool) -> Option<Rect> {
    let (width, height) = size;
    let (down, right) = (radius + height / 2.0 + 4.0, radius + width / 2.0 + 5.0);
    let ways = [Point::new(0.0, down), Point::new(0.0, -down), Point::new(right, 0.0), Point::new(-right, 0.0)];
    let mut best: Option<(f64, Rect)> = None;
    for way in ways {
        let rect = Rect::around(dot + way, width + 4.0, height + 2.0);
        let covered: f64 = taken.iter().map(|other| rect.covered_by(*other)).sum();
        if covered == 0.0 {
            return Some(rect);
        }
        if best.is_none_or(|(least, _)| covered < least) {
            best = Some((covered, rect));
        }
    }
    best.filter(|_| must_fit).map(|(_, rect)| rect)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_avoid_each_other() {
        let (dot, size) = (Point::new(100.0, 100.0), (40.0, 12.0));
        let below = place_label(dot, 5.0, size, &[], false).unwrap();
        assert_eq!(below.middle(), Point::new(100.0, 115.0));
        let above = place_label(dot, 5.0, size, &[below], false).unwrap();
        assert!(above.middle().y < 100.0);
        let everywhere = Rect { left: 0.0, top: 0.0, width: 200.0, height: 200.0 };
        assert_eq!(place_label(dot, 5.0, size, &[everywhere], false), None);
        assert!(place_label(dot, 5.0, size, &[everywhere], true).is_some());
    }
}
