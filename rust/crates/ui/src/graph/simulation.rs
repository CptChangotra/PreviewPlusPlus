//! Finds a place for every document: linked ones attract, all others keep their distance.

use model::pdf::Point;

const LINK_LENGTH: f64 = 90.0;
const REPULSION: f64 = 5_200.0;
const LINK_STRENGTH: f64 = 0.06;
const GRAVITY: f64 = 0.012;
/// Documents further apart than this ignore each other, which keeps large graphs quick.
const REACH: f64 = 420.0;
const COOLING: f64 = 0.985;
const COLD: f64 = 0.02;

#[derive(Clone, Debug, PartialEq)]
pub struct Simulation {
    pub places: Vec<Point>,
    speeds: Vec<Point>,
    edges: Vec<(usize, usize)>,
    heat: f64,
}

impl Simulation {
    pub fn new(count: usize, edges: Vec<(usize, usize)>) -> Self {
        // A sunflower: evenly spread, never two in one place, and the same every time.
        let place = |index: usize| {
            let (radius, angle) = (28.0 * (index as f64 + 0.5).sqrt(), index as f64 * 2.399_963);
            Point { x: radius * angle.cos(), y: radius * angle.sin() }
        };
        Self { places: (0..count).map(place).collect(), speeds: vec![Point::default(); count], edges, heat: 1.0 }
    }

    pub fn is_settled(&self) -> bool {
        self.heat < COLD
    }

    /// Lets everything move again, for example around a dot that was dragged.
    pub fn warm_up(&mut self) {
        self.heat = self.heat.max(0.4);
    }

    /// Moves everything a little. `held` stays where it is.
    pub fn step(&mut self, held: Option<usize>) {
        let mut forces = vec![Point::default(); self.places.len()];
        for (index, place) in self.places.iter().enumerate() {
            forces[index].x -= place.x * GRAVITY;
            forces[index].y -= place.y * GRAVITY;
            for other in index + 1..self.places.len() {
                let (dx, dy) = (place.x - self.places[other].x, place.y - self.places[other].y);
                if dx.abs() > REACH || dy.abs() > REACH {
                    continue;
                }
                let squared = (dx * dx + dy * dy).max(25.0);
                let push = REPULSION / (squared * squared.sqrt());
                push_apart(&mut forces, index, other, dx * push, dy * push);
            }
        }
        for &(from, to) in &self.edges {
            let (dx, dy) = (self.places[to].x - self.places[from].x, self.places[to].y - self.places[from].y);
            let length = dx.hypot(dy).max(1.0);
            let pull = LINK_STRENGTH * (length - LINK_LENGTH) / length;
            push_apart(&mut forces, from, to, dx * pull, dy * pull);
        }
        for (index, force) in forces.into_iter().enumerate().filter(|(index, _)| Some(*index) != held) {
            let speed = &mut self.speeds[index];
            speed.x = (speed.x + force.x) * 0.82;
            speed.y = (speed.y + force.y) * 0.82;
            self.places[index].x += speed.x * self.heat;
            self.places[index].y += speed.y * self.heat;
        }
        self.heat *= COOLING;
    }
}

fn push_apart(forces: &mut [Point], one: usize, other: usize, x: f64, y: f64) {
    forces[one].x += x;
    forces[one].y += y;
    forces[other].x -= x;
    forces[other].y -= y;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn distance(simulation: &Simulation, a: usize, b: usize) -> f64 {
        let (a, b) = (simulation.places[a], simulation.places[b]);
        (a.x - b.x).hypot(a.y - b.y)
    }

    #[test]
    fn linked_documents_end_up_closer_than_others() {
        let mut simulation = Simulation::new(20, vec![(0, 19)]);
        let mut steps = 0;
        while !simulation.is_settled() {
            simulation.step(None);
            steps += 1;
        }
        assert!(steps < 400, "it comes to rest");
        assert!(distance(&simulation, 0, 19) < distance(&simulation, 0, 18));
        assert!(simulation.places.iter().all(|place| place.x.is_finite() && place.x.abs() < 2_000.0));
    }

    #[test]
    fn a_held_dot_does_not_move() {
        let mut simulation = Simulation::new(3, vec![(0, 1)]);
        let before = simulation.places[1];
        simulation.step(Some(1));
        assert_eq!(simulation.places[1], before);
    }
}
