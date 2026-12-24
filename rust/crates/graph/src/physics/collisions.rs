//! No two dots cover each other.

use super::Simulation;
use crate::Point;

const PASSES: usize = 2;
/// How much of their speed two dots keep when they bounce.
const BOUNCE: f64 = 0.35;

impl Simulation {
    pub(super) fn push_apart(&mut self) {
        let mut grid = std::mem::replace(&mut self.grid, crate::grid::Grid::new(48.0));
        for _ in 0..PASSES {
            grid.fill(&self.places);
            for a in 0..self.places.len() {
                for b in grid.near(self.places[a], 48.0).filter(|b| *b > a) {
                    self.collide(a, b);
                }
            }
        }
        self.grid = grid;
    }

    fn collide(&mut self, a: usize, b: usize) {
        let least = self.room[a] + self.room[b];
        let mut way = self.places[a] - self.places[b];
        if way.length_squared() >= least * least {
            return;
        }
        if way.length_squared() < 0.0001 {
            way = Point::at_angle((a ^ b) as f64 * 1.13 + 0.37, 0.05);
        }
        let distance = way.length();
        let direction = way / distance;
        // A dot in the hand stays there. The other one goes the whole way.
        let (share_a, share_b) = match (self.is_held(a), self.is_held(b)) {
            (true, _) => (0.0, 1.0),
            (_, true) => (1.0, 0.0),
            _ => (0.5, 0.5),
        };
        let overlap = direction * (least - distance);
        self.places[a] += overlap * share_a;
        self.places[b] -= overlap * share_b;

        let closing = (self.speeds[a] - self.speeds[b]).dot(direction);
        if closing < 0.0 && (self.heat > 0.02 || self.held.is_some()) {
            let push = direction * (-(1.0 + BOUNCE) * closing);
            self.speeds[a] += push * share_a;
            self.speeds[b] -= push * share_b;
        }
    }
}
