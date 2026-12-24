//! The opening: all dots spring out of the middle with a little swirl.

use crate::Point;
use std::f64::consts::PI;

const DURATION: f64 = 1.35;

#[derive(Clone, Copy, Debug)]
pub struct Bloom {
    middle: Point,
    /// Begins with the first picture that anyone sees of it.
    start: Option<f64>,
    elapsed: f64,
}

impl Bloom {
    pub fn around(middle: Point) -> Self {
        Self { middle, start: None, elapsed: 0.0 }
    }

    /// Returns whether it goes on.
    pub fn advance(&mut self, now: f64) -> bool {
        self.elapsed = (now - *self.start.get_or_insert(now)).max(0.0);
        self.elapsed < DURATION
    }

    pub fn drift(&self) -> f64 {
        (PI * self.elapsed / DURATION).sin()
    }

    /// Where a dot is drawn, how strongly, and how large.
    pub fn at(&self, place: Point, index: usize) -> (Point, f64, f64) {
        // They do not all start at once.
        let late = (index % 9) as f64 * 0.02;
        let time = (self.elapsed - late).max(0.0);
        let share = (time / (DURATION - late)).min(1.0);
        let envelope = (-4.8 * share).exp() * (1.0 - share);
        let spring = 1.0 - envelope * ((9.5 * share).cos() + 0.45 * (9.5 * share).sin());
        let (sin, cos) = (0.38 * envelope * (5.5 * share).cos()).sin_cos();
        let way = place - self.middle;
        let turned = Point::new(way.x * cos - way.y * sin, way.x * sin + way.y * cos);
        let strength = 0.15 + 0.85 * (time / 0.22).min(1.0);
        let scale = 0.35 + 0.65 * spring.clamp(0.0, 1.12);
        (self.middle + turned * (0.08 + 0.92 * spring), strength, scale)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dots_come_out_of_the_middle_and_end_in_their_places() {
        let mut bloom = Bloom::around(Point::ZERO);
        let place = Point::new(100.0, 0.0);
        assert!(bloom.advance(10.0));
        let (first, strength, _) = bloom.at(place, 0);
        assert!(first.length() < 20.0 && strength < 0.2);
        assert!(!bloom.advance(10.001 + DURATION));
        let (last, strength, scale) = bloom.at(place, 0);
        assert!((last - place).length() < 1e-9);
        assert_eq!((strength, scale), (1.0, 1.0));
    }
}
