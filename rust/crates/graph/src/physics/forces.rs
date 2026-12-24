//! All dots push each other away, links pull them together, and the middle holds them.

use super::{Simulation, tree::Tree};
use crate::{GOLDEN_ANGLE, Point};

const REPULSION: f64 = 1350.0;
/// More dots than this are pushed by groups instead of one by one.
const ONE_BY_ONE: usize = 300;
/// The gap that a link leaves between two dots.
const LINK: f64 = 60.0;
const GRAVITY: f64 = 0.015;

impl Simulation {
    pub(super) fn add_up_forces(&mut self) {
        self.forces.fill(Point::ZERO);
        if self.places.len() <= ONE_BY_ONE {
            self.push_one_by_one();
        } else {
            let tree = Tree::of(&self.places, &self.weights);
            for (index, force) in self.forces.iter_mut().enumerate() {
                *force = tree.push(index, self.places[index], self.weights[index]) * REPULSION;
            }
        }
        self.pull_links();
        self.hold_together();
    }

    fn push_one_by_one(&mut self) {
        for a in 0..self.places.len() {
            for b in a + 1..self.places.len() {
                let mut way = self.places[a] - self.places[b];
                if way == Point::ZERO {
                    way = apart(a, b);
                }
                let weight = (self.weights[a] + self.weights[b]) / 2.0;
                let push = push(way) * (REPULSION * weight);
                self.forces[a] += push;
                self.forces[b] -= push;
            }
        }
    }

    fn pull_links(&mut self) {
        for &(a, b) in &self.edges {
            let way = self.places[b] - self.places[a];
            let distance = way.length().max(1.0);
            let rest = LINK + self.radii[a] + self.radii[b];
            // Dots with many links are pulled by each of them only gently.
            let fewest = self.links[a].min(self.links[b]).max(1) as f64;
            let strength = (0.13 / fewest.sqrt()).max(0.036);
            let pull = way / distance * ((distance - rest) * strength);
            self.forces[a] += pull;
            self.forces[b] -= pull;
        }
    }

    /// Linked dots are drawn to the middle, lonely ones to a ring around them.
    fn hold_together(&mut self) {
        let linked = || self.places.iter().zip(&self.links).filter(|(_, links)| **links > 0).map(|(place, _)| *place);
        let count = linked().count();
        let extent = match count {
            0 => 0.0,
            _ => ((linked().map(Point::length_squared).sum::<f64>() / count as f64).sqrt() * 1.4).max(70.0),
        };
        let lonely = (self.places.len() - count).max(1) as f64;
        let ring = if extent > 0.0 { extent + 95.0 } else { 50.0 } + lonely.sqrt() * 12.0;
        for (index, force) in self.forces.iter_mut().enumerate() {
            let place = self.places[index];
            let distance = place.length();
            *force += if self.links[index] > 0 {
                place * -GRAVITY
            } else if distance < 1.0 {
                Point::at_angle(index as f64 * GOLDEN_ANGLE, 2.5)
            } else {
                place / distance * ((ring - distance) * 0.055)
            };
        }
    }
}

/// Weaker with the square of the distance, but never endless.
pub(super) fn push(way: Point) -> Point {
    let squared = way.length_squared().max(25.0);
    way / (squared.sqrt() * squared)
}

/// Two dots in the same place need some direction to go.
pub(super) fn apart(a: usize, b: usize) -> Point {
    Point::new((a % 7) as f64 * 0.05 - 0.12, (b % 5) as f64 * 0.05 - 0.12)
}
