//! Where a picture is on a page, how far it is turned and which part of it shows
//! (Swift: ImageObjectDraft in ImageObjectController.swift).

use super::{Point, Rect};
use serde::{Deserialize, Serialize};

/// Smaller pictures cannot be grabbed any more, in points.
const LEAST: f64 = 12.0;
/// This near to upright or lying, it means exactly that, in degrees.
const SNAP: f64 = 3.0;
const STEP: f64 = 15.0;

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Placement {
    /// The visible part, before it is turned around its middle.
    pub rect: Rect,
    /// Clockwise, in degrees from 0 to 360.
    pub turn: f64,
    /// The visible part as a share of the whole picture, from its upper left corner.
    pub crop: Rect,
}

/// A handle at a side or a corner: -1 is left or above, 1 is right or below, 0 is neither.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Grip {
    pub x: i8,
    pub y: i8,
}

impl Grip {
    pub const ALL: [Self; 8] = [
        Self { x: -1, y: -1 },
        Self { x: 0, y: -1 },
        Self { x: 1, y: -1 },
        Self { x: 1, y: 0 },
        Self { x: 1, y: 1 },
        Self { x: 0, y: 1 },
        Self { x: -1, y: 1 },
        Self { x: -1, y: 0 },
    ];

    const fn is_corner(self) -> bool {
        self.x != 0 && self.y != 0
    }

    fn direction(self) -> (f64, f64) {
        (self.x.into(), self.y.into())
    }
}

impl Placement {
    pub const WHOLE: Rect = Rect { x: 0.0, y: 0.0, width: 1.0, height: 1.0 };

    /// Upright and complete.
    pub fn upright(rect: Rect) -> Self {
        Self { rect, turn: 0.0, crop: Self::WHOLE }
    }

    /// A pasted picture: as large as it is, but it leaves most of the page free.
    pub fn of_size(width: f64, height: f64, center: Point, page: (f64, f64)) -> Self {
        let (width, height) = (width.max(1.0), height.max(1.0));
        let shrink = (page.0 * 0.6 / width).min(page.1 * 0.6 / height).min(1.0);
        let scale = shrink.max(24.0 / width.min(height));
        let size = Rect { x: 0.0, y: 0.0, width: width * scale, height: height * scale };
        Self::upright(size.centered_at(center)).within(page)
    }

    /// From the middle of the picture, along its own sides, to a point on the page.
    fn to_page(self, x: f64, y: f64) -> Point {
        let (sin, cos) = self.turn.to_radians().sin_cos();
        let middle = self.rect.center();
        Point { x: middle.x + x * cos - y * sin, y: middle.y + x * sin + y * cos }
    }

    fn to_picture(self, point: Point) -> (f64, f64) {
        let (sin, cos) = self.turn.to_radians().sin_cos();
        let middle = self.rect.center();
        let (x, y) = (point.x - middle.x, point.y - middle.y);
        (x * cos + y * sin, y * cos - x * sin)
    }

    pub fn corners(self) -> [Point; 4] {
        let (x, y) = (self.rect.width / 2.0, self.rect.height / 2.0);
        [(-x, -y), (x, -y), (x, y), (-x, y)].map(|(x, y)| self.to_page(x, y))
    }

    pub fn bounds(self) -> Rect {
        Rect::around(self.corners()).unwrap_or_default()
    }

    pub fn contains(self, point: Point) -> bool {
        let (x, y) = self.to_picture(point);
        x.abs() <= self.rect.width / 2.0 && y.abs() <= self.rect.height / 2.0
    }

    /// Where a handle is.
    pub fn grip(self, grip: Grip) -> Point {
        let (x, y) = grip.direction();
        self.to_page(x * self.rect.width / 2.0, y * self.rect.height / 2.0)
    }

    /// The handle that turns it, on a stem above the middle.
    pub fn turning_grip(self, stem: f64) -> Point {
        self.to_page(0.0, -self.rect.height / 2.0 - stem)
    }

    /// The whole picture, of which `rect` is a part.
    pub fn whole(self) -> Self {
        let (width, height) = (self.rect.width / self.crop.width, self.rect.height / self.crop.height);
        let x = (0.5 - self.crop.x) * width - self.rect.width / 2.0;
        let y = (0.5 - self.crop.y) * height - self.rect.height / 2.0;
        let rect = Rect { x: 0.0, y: 0.0, width, height }.centered_at(self.to_page(x, y));
        Self { rect, turn: self.turn, crop: Self::WHOLE }
    }

    /// The opposite handle stays where it is, or the middle does. `is_free` lets corners change the proportions.
    pub fn resized(self, grip: Grip, to: Point, is_free: bool, from_middle: bool) -> Self {
        let ((x, y), (dx, dy)) = (self.to_picture(to), grip.direction());
        let (width, height) = (self.rect.width, self.rect.height);
        let length = |at: f64, direction: f64, before: f64| match (direction == 0.0, from_middle) {
            (true, _) => before,
            (false, true) => (at * direction * 2.0).max(LEAST),
            (false, false) => (at * direction + before / 2.0).max(LEAST),
        };
        let (mut new_width, mut new_height) = (length(x, dx, width), length(y, dy, height));
        if grip.is_corner() && !is_free {
            let least = LEAST / width.min(height);
            let scale = (new_width / width).max(new_height / height).max(least);
            (new_width, new_height) = (width * scale, height * scale);
        }
        let middle = if from_middle {
            self.rect.center()
        } else {
            self.to_page(dx * (new_width - width) / 2.0, dy * (new_height - height) / 2.0)
        };
        let rect = Rect { x: 0.0, y: 0.0, width: new_width, height: new_height }.centered_at(middle);
        Self { rect, ..self }
    }

    /// Turned so that the handle above it points at `to`.
    pub fn turned_towards(self, to: Point, in_steps: bool) -> Self {
        let middle = self.rect.center();
        let angle = (to.x - middle.x).atan2(middle.y - to.y).to_degrees();
        let quarter = (angle / 90.0).round() * 90.0;
        let angle = match (in_steps, (angle - quarter).abs() < SNAP) {
            (true, _) => (angle / STEP).round() * STEP,
            (false, true) => quarter,
            (false, false) => angle,
        };
        self.turned_to(angle)
    }

    pub fn turned_to(self, angle: f64) -> Self {
        Self { turn: angle.rem_euclid(360.0), ..self }
    }

    /// Shows more or less of the picture, which itself stays where it is.
    pub fn cropped(self, grip: Grip, to: Point) -> Self {
        let ((x, y), (dx, dy)) = (self.to_picture(to), grip.direction());
        let (left, right, crop_x, crop_width) = trim(x, dx, self.rect.width, self.crop.x, self.crop.width);
        let (top, bottom, crop_y, crop_height) = trim(y, dy, self.rect.height, self.crop.y, self.crop.height);
        let middle = self.to_page((left + right) / 2.0, (top + bottom) / 2.0);
        Self {
            rect: Rect { x: 0.0, y: 0.0, width: right - left, height: bottom - top }.centered_at(middle),
            turn: self.turn,
            crop: Rect { x: crop_x, y: crop_y, width: crop_width, height: crop_height },
        }
    }

    /// Moves the picture behind the frame. `from` and `to` are points on the page.
    pub fn panned(self, from: Point, to: Point) -> Self {
        let ((x1, y1), (x2, y2)) = (self.to_picture(from), self.to_picture(to));
        let shift =
            |start: f64, share: f64, by: f64, length: f64| (start - by * share / length).clamp(0.0, 1.0 - share);
        let crop = Rect {
            x: shift(self.crop.x, self.crop.width, x2 - x1, self.rect.width),
            y: shift(self.crop.y, self.crop.height, y2 - y1, self.rect.height),
            ..self.crop
        };
        Self { crop, ..self }
    }

    pub fn is_cropped(self) -> bool {
        self.crop != Self::WHOLE
    }

    /// Not larger than the page, and with its middle on it.
    pub fn within(self, (width, height): (f64, f64)) -> Self {
        let scale = (width / self.rect.width).min(height / self.rect.height).min(1.0);
        let middle = self.rect.center();
        let middle = Point { x: middle.x.clamp(0.0, width), y: middle.y.clamp(0.0, height) };
        let size = Rect { width: self.rect.width * scale, height: self.rect.height * scale, ..self.rect };
        Self { rect: size.centered_at(middle), ..self }
    }
}

/// Moves one edge of the visible part. Returns both edges, seen from the middle, and the new share.
fn trim(to: f64, direction: f64, length: f64, start: f64, share: f64) -> (f64, f64, f64, f64) {
    let whole = length / share;
    let first = -length / 2.0 - start * whole;
    let (mut low, mut high) = (-length / 2.0, length / 2.0);
    let least = LEAST.min(length);
    if direction < 0.0 {
        low = to.clamp(first.min(high - least), high - least);
    } else if direction > 0.0 {
        high = to.clamp(low + least, (first + whole).max(low + least));
    }
    (low, high, ((low - first) / whole).max(0.0), ((high - low) / whole).min(1.0))
}

#[cfg(test)]
mod tests {
    use super::*;

    const LEFT: Grip = Grip { x: -1, y: 0 };
    const LOWER_RIGHT: Grip = Grip { x: 1, y: 1 };

    fn placement() -> Placement {
        Placement::upright(Rect { x: 100.0, y: 100.0, width: 80.0, height: 40.0 })
    }

    fn assert_near(a: Rect, b: Rect) {
        let parts = |rect: Rect| [rect.x, rect.y, rect.width, rect.height];
        assert!(parts(a).iter().zip(parts(b)).all(|(a, b)| (a - b).abs() < 1e-9), "{a:?} is not {b:?}");
    }

    #[test]
    fn corners_keep_the_proportions() {
        let grown = placement().resized(LOWER_RIGHT, Point { x: 260.0, y: 150.0 }, false, false);
        assert_near(grown.rect, Rect { x: 100.0, y: 100.0, width: 160.0, height: 80.0 });
        let free = placement().resized(LOWER_RIGHT, Point { x: 260.0, y: 150.0 }, true, false);
        assert_near(free.rect, Rect { x: 100.0, y: 100.0, width: 160.0, height: 50.0 });
        let middle = placement().resized(LEFT, Point { x: 90.0, y: 0.0 }, false, true);
        assert_near(middle.rect, Rect { x: 90.0, y: 100.0, width: 100.0, height: 40.0 });
        assert_eq!(placement().resized(LEFT, Point { x: 900.0, y: 0.0 }, false, false).rect.width, 12.0);
    }

    #[test]
    fn a_turned_picture_grows_along_its_own_sides() {
        let turned = placement().turned_to(90.0);
        assert_near(turned.bounds(), Rect { x: 120.0, y: 80.0, width: 40.0, height: 80.0 });
        // Its right side is below now, and the upper end stays.
        let grown = turned.resized(Grip { x: 1, y: 0 }, Point { x: 140.0, y: 200.0 }, false, false);
        assert_near(grown.bounds(), Rect { x: 120.0, y: 80.0, width: 40.0, height: 120.0 });
        assert!(turned.contains(Point { x: 140.0, y: 155.0 }) && !turned.contains(Point { x: 105.0, y: 120.0 }));
    }

    #[test]
    fn turning_snaps_to_quarters() {
        let middle = placement().rect.center();
        let towards =
            |x: f64, y: f64, steps| placement().turned_towards(Point { x: middle.x + x, y: middle.y + y }, steps).turn;
        assert_eq!(towards(100.0, 2.0, false), 90.0);
        assert_eq!(towards(0.0, -50.0, false), 0.0);
        assert_eq!(towards(-100.0, 0.0, false), 270.0);
        assert!((towards(100.0, -100.0, false) - 45.0).abs() < 1e-9);
        assert_eq!(towards(100.0, -80.0, true), 45.0);
    }

    #[test]
    fn cropping_leaves_the_picture_in_its_place() {
        let turned = placement().turned_to(30.0);
        let whole = turned.whole();
        let cropped = turned.cropped(LEFT, turned.to_page(-20.0, 0.0));
        assert!((cropped.crop.x - 0.25).abs() < 1e-9 && (cropped.crop.width - 0.75).abs() < 1e-9);
        assert_near(cropped.whole().rect, whole.rect);
        // More than everything cannot be seen.
        let back = cropped.cropped(LEFT, turned.to_page(-500.0, 0.0));
        assert_near(back.crop, Placement::WHOLE);
        assert_near(back.rect, turned.rect);

        let panned = cropped.panned(Point { x: 0.0, y: 0.0 }, Point { x: 500.0, y: 300.0 });
        assert_eq!((panned.crop.x, panned.rect), (0.0, cropped.rect));
    }

    #[test]
    fn pasted_pictures_leave_room() {
        let page = (600.0, 800.0);
        let large = Placement::of_size(3000.0, 1000.0, Point { x: 300.0, y: 400.0 }, page);
        assert_near(large.rect, Rect { x: 120.0, y: 340.0, width: 360.0, height: 120.0 });
        let tiny = Placement::of_size(4.0, 8.0, Point { x: 0.0, y: 0.0 }, page);
        assert_eq!((tiny.rect.width, tiny.rect.height), (24.0, 48.0));
    }
}
