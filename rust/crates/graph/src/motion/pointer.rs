//! Dots near the pointer make room for it, like grass (Swift: advanceCursor in GraphPresentation.swift).
//!
//! All distances are those on the screen, so that it feels the same however far one has zoomed.

use crate::Point;

/// How far the pointer reaches.
const REACH: f64 = 156.0;
const STIFFNESS: f64 = 295.0;
const DAMPING: f64 = 23.0;

#[derive(Clone, Debug, Default)]
pub struct PointerField {
    /// Where the pointer is, in the graph.
    at: Option<Point>,
    before: Option<Point>,
    speed: Point,
    /// How far each dot has moved out of the way, and how fast it does.
    pub offsets: Vec<Point>,
    speeds: Vec<Point>,
    /// 1 right under the pointer, 0 out of its reach.
    pub nearness: Vec<f64>,
}

impl PointerField {
    pub fn reset(&mut self, count: usize) {
        self.offsets = vec![Point::ZERO; count];
        self.speeds = vec![Point::ZERO; count];
        self.nearness = vec![0.0; count];
        (self.before, self.speed) = (None, Point::ZERO);
    }

    /// Returns whether that is news.
    pub fn move_to(&mut self, at: Option<Point>) -> bool {
        let is_new = self.at != at;
        self.at = at;
        if at.is_none() {
            (self.before, self.speed) = (None, Point::ZERO);
        }
        is_new
    }

    /// A dot in the hand is exactly where the hand is.
    pub fn release(&mut self, index: usize) {
        (self.offsets[index], self.speeds[index]) = (Point::ZERO, Point::ZERO);
    }

    /// Returns whether anything still moves.
    pub fn advance(
        &mut self,
        passed: f64,
        zoom: f64,
        places: &[Point],
        hovered: Option<usize>,
        held: Option<usize>,
    ) -> bool {
        let zoom = zoom.max(0.1);
        // The free space lies around the hovered dot. Shaky hands then do not move its neighbours.
        let origin = hovered.map(|index| places[index] + self.offsets[index]).or(self.at);
        let speed = match (self.at, self.before) {
            (Some(at), Some(before)) => (at - before) * (zoom / passed),
            _ => Point::ZERO,
        };
        let speed = speed * (1200.0 / speed.length().max(1.0)).min(1.0);
        self.before = self.at;
        self.speed = self.speed.towards(speed, 1.0 - (-passed * 26.0).exp());
        let step = 1.0 - (-passed * 18.0).exp();
        let mut is_active = false;
        for (index, &place) in places.iter().enumerate() {
            let origin = origin.filter(|_| self.at.is_some() && held != Some(index));
            let (target, nearness) = match origin {
                Some(origin) => self.push((place - origin) * zoom, zoom, index, hovered),
                None => (Point::ZERO, 0.0),
            };
            let change = nearness - self.nearness[index];
            if change.abs() > 0.005 {
                self.nearness[index] += change * step;
                is_active = true;
            } else {
                self.nearness[index] = nearness;
            }
            is_active |= self.spring(index, target, passed, zoom);
        }
        is_active
    }

    /// Where the pointer wants a dot to go, and how near it is. `way` leads from the pointer to the dot.
    fn push(&mut self, way: Point, zoom: f64, index: usize, hovered: Option<usize>) -> (Point, f64) {
        let distance = way.length();
        if distance >= REACH {
            return (Point::ZERO, 0.0);
        }
        let near = 1.0 - distance / REACH;
        let strength = near * near * (3.0 - 2.0 * near);
        if hovered == Some(index) {
            // It stays where it was caught.
            self.speeds[index] = Point::ZERO;
            return (self.offsets[index], strength);
        }
        if distance <= 0.0 {
            return (Point::ZERO, strength);
        }
        // Right before the pointer the push ends. A dot must not run away from a slow hand.
        let taper = ((distance - 18.0) / 34.0).clamp(0.0, 1.0);
        let (push, wake) = if hovered.is_some() {
            (((62.0 - distance).max(0.0) * 0.72).min(32.0).max(12.0 * taper), 0.0)
        } else {
            (12.0 * taper - 0.10 * distance.min(18.0) * (1.0 - taper), 0.008 * taper)
        };
        ((way / distance * push + self.speed * wake) * (strength / zoom), strength)
    }

    fn spring(&mut self, index: usize, target: Point, passed: f64, zoom: f64) -> bool {
        let (mut offset, mut speed) = (self.offsets[index], self.speeds[index]);
        let sum = |point: Point| (point.x.abs() + point.y.abs()) * zoom;
        if sum(target - offset) < 0.025 && sum(speed) < 0.4 {
            (self.offsets[index], self.speeds[index]) = (target, Point::ZERO);
            return false;
        }
        // Small steps, so that a slow picture does not make it explode.
        let steps = (passed * 90.0).ceil().max(1.0);
        let time = passed / steps;
        for _ in 0..steps as usize {
            speed += ((target - offset) * STIFFNESS - speed * DAMPING) * time;
            offset += speed * time;
        }
        (self.offsets[index], self.speeds[index]) = (offset, speed);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dots_make_room_and_come_back() {
        let places = [Point::ZERO, Point::new(40.0, 0.0), Point::new(400.0, 0.0)];
        let mut field = PointerField::default();
        field.reset(3);
        assert!(field.move_to(Some(Point::ZERO)));
        for _ in 0..200 {
            field.advance(1.0 / 60.0, 1.0, &places, Some(0), None);
        }
        assert_eq!(field.offsets[0], Point::ZERO);
        assert!(field.offsets[1].x > 5.0);
        assert_eq!(field.offsets[2], Point::ZERO);
        assert!(field.nearness[0] > 0.9 && field.nearness[2] == 0.0);

        field.move_to(None);
        let frames = (0..400).take_while(|_| field.advance(1.0 / 60.0, 1.0, &places, None, None)).count();
        assert!(frames < 200);
        assert_eq!(field.offsets, [Point::ZERO; 3]);
    }
}
