//! The round grips of a text box (Swift: PDFTextBoxResizeGrip.swift).

use model::pdf::{Point, Rect};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BoxGrip {
    Left,
    Right,
    Corner,
}

const LEAST_WIDTH: f64 = 50.0;
const LEAST_HEIGHT: f64 = 24.0;

impl BoxGrip {
    pub const ALL: [Self; 3] = [Self::Left, Self::Right, Self::Corner];

    pub fn position(self, rect: Rect) -> Point {
        match self {
            Self::Left => Point { x: rect.x, y: rect.center().y },
            Self::Right => Point { x: rect.right(), y: rect.center().y },
            Self::Corner => Point { x: rect.right(), y: rect.bottom() },
        }
    }

    /// The grip at a point, no further away than `reach` to each side.
    pub fn at(rect: Rect, point: Point, reach: f64) -> Option<Self> {
        Self::ALL.into_iter().find(|grip| {
            let position = grip.position(rect);
            (position.x - point.x).abs().max((position.y - point.y).abs()) <= reach
        })
    }

    pub const fn cursor(self) -> &'static str {
        match self {
            Self::Left | Self::Right => "ew-resize",
            Self::Corner => "crosshair",
        }
    }

    /// The box after the grip was pulled by a distance. It stays on the page.
    pub fn pulled(self, rect: Rect, (dx, dy): (f64, f64), page: (f64, f64)) -> Rect {
        let least = LEAST_WIDTH.min(rect.width);
        let (mut left, mut right, mut bottom) = (rect.x, rect.right(), rect.bottom());
        match self {
            Self::Left => left = (left + dx).min(right - least).max(0.0),
            Self::Right | Self::Corner => right = (right + dx).max(left + least).min(page.0),
        }
        if self == Self::Corner {
            bottom = (bottom + dy).max(rect.y + LEAST_HEIGHT.min(rect.height)).min(page.1);
        }
        Rect { x: left, y: rect.y, width: right - left, height: bottom - rect.y }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const BOX: Rect = Rect { x: 100.0, y: 100.0, width: 140.0, height: 28.0 };
    const PAGE: (f64, f64) = (600.0, 800.0);

    #[test]
    fn grips_move_only_their_own_edges() {
        assert_eq!(BoxGrip::Left.pulled(BOX, (-30.0, 50.0), PAGE), Rect { x: 70.0, width: 170.0, ..BOX });
        assert_eq!(BoxGrip::Right.pulled(BOX, (20.0, 50.0), PAGE), Rect { width: 160.0, ..BOX });
        assert_eq!(BoxGrip::Corner.pulled(BOX, (20.0, 50.0), PAGE), Rect { width: 160.0, height: 78.0, ..BOX });
    }

    #[test]
    fn boxes_neither_vanish_nor_leave_the_page() {
        assert_eq!(BoxGrip::Left.pulled(BOX, (900.0, 0.0), PAGE).width, 50.0);
        assert_eq!(BoxGrip::Corner.pulled(BOX, (-900.0, -900.0), PAGE), Rect { width: 50.0, height: 24.0, ..BOX });
        assert_eq!(BoxGrip::Right.pulled(BOX, (900.0, 0.0), PAGE).right(), 600.0);
    }

    #[test]
    fn a_grip_is_found_around_its_middle() {
        assert_eq!(BoxGrip::at(BOX, Point { x: 243.0, y: 130.0 }, 7.0), Some(BoxGrip::Corner));
        assert_eq!(BoxGrip::at(BOX, Point { x: 94.0, y: 114.0 }, 7.0), Some(BoxGrip::Left));
        assert_eq!(BoxGrip::at(BOX, Point { x: 170.0, y: 114.0 }, 7.0), None);
    }
}
