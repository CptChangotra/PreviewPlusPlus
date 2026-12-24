//! Points and rectangles on a page.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub fn spanning(a: Point, b: Point) -> Self {
        Self { x: a.x.min(b.x), y: a.y.min(b.y), width: (a.x - b.x).abs(), height: (a.y - b.y).abs() }
    }

    /// The smallest rectangle around `points`, or `None` when there are none.
    pub fn around(points: impl IntoIterator<Item = Point>) -> Option<Self> {
        let mut points = points.into_iter();
        let first = points.next()?;
        let (low, high) = points.fold((first, first), |(low, high), p| {
            (Point { x: low.x.min(p.x), y: low.y.min(p.y) }, Point { x: high.x.max(p.x), y: high.y.max(p.y) })
        });
        Some(Self::spanning(low, high))
    }

    pub fn center(&self) -> Point {
        Point { x: self.x + self.width / 2.0, y: self.y + self.height / 2.0 }
    }

    /// The same size around another point.
    pub fn centered_at(&self, center: Point) -> Self {
        Self { x: center.x - self.width / 2.0, y: center.y - self.height / 2.0, ..*self }
    }

    /// No larger than a page of this size, and nowhere outside of it.
    pub fn within(&self, page_width: f64, page_height: f64) -> Self {
        let (width, height) = (self.width.clamp(1.0, page_width), self.height.clamp(1.0, page_height));
        let (x, y) = (self.x.clamp(0.0, page_width - width), self.y.clamp(0.0, page_height - height));
        Self { x, y, width, height }
    }

    pub fn right(&self) -> f64 {
        self.x + self.width
    }

    pub fn bottom(&self) -> f64 {
        self.y + self.height
    }

    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.x && p.x <= self.right() && p.y >= self.y && p.y <= self.bottom()
    }

    /// The largest rectangle with the given proportions (width divided by height) in the middle of this one.
    pub fn inscribed(&self, aspect: f64) -> Self {
        let width = self.width.min(self.height * aspect);
        let height = width / aspect;
        let (x, y) = (self.x + (self.width - width) / 2.0, self.y + (self.height - height) / 2.0);
        Self { x, y, width, height }
    }

    pub fn expanded(&self, by: f64) -> Self {
        Self { x: self.x - by, y: self.y - by, width: self.width + 2.0 * by, height: self.height + 2.0 * by }
    }

    pub fn union(&self, other: &Self) -> Self {
        let (x, y) = (self.x.min(other.x), self.y.min(other.y));
        Self { x, y, width: self.right().max(other.right()) - x, height: self.bottom().max(other.bottom()) - y }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn inscribed_rectangles_keep_their_proportions() {
        let area = Rect { x: 10.0, y: 10.0, width: 100.0, height: 100.0 };
        assert_eq!(area.inscribed(2.0), Rect { x: 10.0, y: 35.0, width: 100.0, height: 50.0 });
        assert_eq!(area.inscribed(0.5), Rect { x: 35.0, y: 10.0, width: 50.0, height: 100.0 });
    }
}
