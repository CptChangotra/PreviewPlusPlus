//! Pushes and pulls the dots until they are at rest (Swift: GraphPhysicsSimulation).

mod collisions;
mod forces;
mod tree;

use crate::{
    GOLDEN_ANGLE, Point, Snapshot,
    grid::Grid,
    sizes::{elbow_room, radius, weight},
};

/// Cooler than this, and slower than that, nothing moves visibly any more.
const COLD: f64 = 0.005;
const SLOW: f64 = 0.06;
const TOP_SPEED: f64 = 42.0;
/// How hard a dot can be thrown.
const TOP_THROW: f64 = 24.0;

/// How quickly the dots calm down.
#[derive(Clone, Copy, Debug)]
pub struct Pace {
    /// What is left of the speed after a step.
    pub glide: f64,
    /// What is lost of the heat in a step.
    pub cooling: f64,
}

#[derive(Clone, Debug)]
pub struct Simulation {
    pub places: Vec<Point>,
    pub speeds: Vec<Point>,
    pub is_settled: bool,
    /// The dot in the hand, and where the hand is.
    held: Option<(usize, Point)>,
    throw: Point,
    links: Vec<usize>,
    weights: Vec<f64>,
    radii: Vec<f64>,
    room: Vec<f64>,
    edges: Vec<(usize, usize)>,
    pace: Pace,
    /// All forces grow with it. It cools down to `rest_heat`.
    heat: f64,
    rest_heat: f64,
    forces: Vec<Point>,
    grid: Grid,
}

impl Simulation {
    pub fn new(snapshot: &Snapshot, pace: Pace, is_settled: bool) -> Self {
        let links: Vec<usize> = snapshot.nodes.iter().map(|node| node.links).collect();
        Self {
            places: snapshot.nodes.iter().map(|node| node.place).collect(),
            speeds: vec![Point::ZERO; links.len()],
            is_settled,
            held: None,
            throw: Point::ZERO,
            weights: links.iter().map(|links| weight(*links)).collect(),
            radii: links.iter().map(|links| radius(*links)).collect(),
            room: links.iter().map(|links| elbow_room(*links)).collect(),
            edges: snapshot.edges.clone(),
            pace,
            heat: if is_settled { 0.0 } else { 1.0 },
            rest_heat: 0.0,
            forces: vec![Point::ZERO; links.len()],
            grid: Grid::new(48.0),
            links,
        }
    }

    fn wake(&mut self, heat: f64, rest_heat: f64) {
        self.heat = self.heat.max(heat);
        self.rest_heat = rest_heat;
        self.is_settled = false;
    }

    /// Draws everything together a little, so that it springs back into its places.
    pub fn nudge(&mut self, strength: f64) {
        if self.places.len() < 2 {
            return;
        }
        let middle = Point::middle_of(&self.places);
        let spiral = (strength / 6.5).clamp(0.5, 1.5) * 6.5;
        for index in 0..self.places.len() {
            if self.is_held(index) {
                continue;
            }
            let way = self.places[index] - middle;
            let outwards = way / way.length().max(1.0);
            let along = Point::new(-outwards.y, outwards.x);
            let swirl = Point::at_angle(index as f64 * GOLDEN_ANGLE, 1.0);
            self.places[index] = middle + way * 0.72 + swirl * spiral;
            let push = strength * (0.7 + 0.3 * ((index * 5) % 7) as f64 / 6.0);
            self.speeds[index] += (outwards * 0.72 + along * 0.18 + swirl * 0.35) * push;
        }
        self.wake(0.84, 0.0);
    }

    pub fn grab(&mut self, index: usize, at: Point) {
        self.held = Some((index, at));
        self.throw = Point::ZERO;
        self.put_held(index, at);
        self.wake(0.45, 0.25);
    }

    pub fn pull(&mut self, to: Point) {
        let Some((index, from)) = self.held else { return };
        self.throw = self.throw * 0.45 + (to - from) * 0.55;
        self.held = Some((index, to));
        self.put_held(index, to);
        self.heat = self.heat.max(0.30);
        self.is_settled = false;
    }

    /// The dot flies on a little in the direction it was pulled.
    pub fn let_go(&mut self) {
        if let Some((index, _)) = self.held.take() {
            self.speeds[index] = (self.throw * 0.65).limited(TOP_THROW);
        }
        self.throw = Point::ZERO;
        self.wake(0.38, 0.0);
    }

    fn put_held(&mut self, index: usize, at: Point) {
        self.places[index] = at;
        self.speeds[index] = Point::ZERO;
    }

    fn is_held(&self, index: usize) -> bool {
        self.held.is_some_and(|(held, _)| held == index)
    }

    pub fn step(&mut self, times: usize) {
        if self.places.len() < 2 {
            self.is_settled = true;
            return;
        }
        // Broken numbers would spread to every dot.
        for point in self.places.iter_mut().chain(&mut self.speeds).filter(|point| !point.is_finite()) {
            *point = Point::ZERO;
        }
        for _ in 0..times {
            if self.is_settled && self.held.is_none() {
                return;
            }
            self.heat += (self.rest_heat - self.heat) * self.pace.cooling;
            self.add_up_forces();
            let fastest = self.advance();
            self.push_apart();
            if self.held.is_none() && self.heat < COLD && fastest < SLOW {
                self.push_apart();
                self.speeds.fill(Point::ZERO);
                self.is_settled = true;
            }
        }
    }

    /// Returns how fast the fastest one is.
    fn advance(&mut self) -> f64 {
        let mut fastest: f64 = 0.0;
        for index in 0..self.places.len() {
            if let Some((_, at)) = self.held.filter(|(held, _)| *held == index) {
                self.put_held(index, at);
                continue;
            }
            let speed = (self.speeds[index] + self.forces[index] * self.heat) * self.pace.glide;
            self.speeds[index] = speed.limited(TOP_SPEED);
            self.places[index] += self.speeds[index];
            fastest = fastest.max(self.speeds[index].length());
        }
        fastest
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Node;
    use model::document::DocumentKind;

    const PACE: Pace = Pace { glide: 0.85, cooling: 0.036 };

    fn snapshot(places: Vec<Point>, edges: Vec<(usize, usize)>) -> Snapshot {
        let links = |index| edges.iter().filter(|(a, b)| *a == index || *b == index).count();
        let node = |(index, place)| Node {
            id: format!("{index}"),
            label: format!("{index}"),
            path: format!("{index}.md"),
            kind: DocumentKind::Markdown,
            is_missing: false,
            links: links(index),
            place,
        };
        let nodes = places.into_iter().enumerate().map(node).collect();
        Snapshot { nodes, edges, ..Snapshot::default() }
    }

    fn assert_apart(simulation: &Simulation) {
        let Simulation { places, room, .. } = simulation;
        for a in 0..places.len() {
            for b in a + 1..places.len() {
                let distance = (places[a] - places[b]).length();
                assert!(distance >= room[a] + room[b] - 0.5, "{a} and {b} are only {distance} apart");
            }
        }
    }

    #[test]
    fn dots_come_to_rest_without_touching() {
        let places = (0..40).map(|index| Point::at_angle(f64::from(index) * 0.4, 4.0)).collect();
        let edges = (1..40).map(|index| if index <= 15 { (0, index) } else { (index - 1, index) }).collect();
        let mut simulation = Simulation::new(&snapshot(places, edges), PACE, false);
        simulation.step(260);
        assert!(simulation.is_settled);
        assert_apart(&simulation);
    }

    #[test]
    fn lonely_dots_lie_around_the_linked_ones() {
        let linked = (0..12).map(|index| Point::new(f64::from(index) * 5.0, f64::from(index % 3) * 5.0));
        let lonely = (0..12).map(|index| Point::at_angle(f64::from(index) / 12.0 * std::f64::consts::TAU, 180.0));
        let edges = (0..12).map(|index| (index, (index + 1) % 12)).collect();
        let mut simulation = Simulation::new(&snapshot(linked.chain(lonely).collect(), edges), PACE, false);
        simulation.step(200);
        let distance = |places: &[Point]| places.iter().map(|place| place.length()).sum::<f64>() / places.len() as f64;
        assert!(distance(&simulation.places[12..]) > distance(&simulation.places[..12]) + 35.0);
    }

    #[test]
    fn many_dots_settle_too() {
        let places =
            (0..500).map(|index| Point::at_angle(f64::from(index) * GOLDEN_ANGLE, 20.0 * f64::from(index + 1).sqrt()));
        let chain = (0..419).map(|index| (index, index + 1));
        let bridges = (0..400).step_by(10).map(|index| (index, index + 17));
        let edges = chain.chain(bridges).collect();
        let mut simulation = Simulation::new(&snapshot(places.collect(), edges), PACE, false);
        simulation.step(260);
        assert!(simulation.is_settled);
        assert_apart(&simulation);
    }

    #[test]
    fn a_pulled_dot_takes_its_neighbour_along_and_can_be_thrown() {
        let pair = snapshot(vec![Point::ZERO, Point::new(70.0, 0.0)], vec![(0, 1)]);
        let mut simulation = Simulation::new(&pair, PACE, true);
        simulation.grab(0, Point::new(0.0, 200.0));
        simulation.step(25);
        assert!(simulation.places[1].y > 20.0);

        simulation.pull(Point::new(0.0, 240.0));
        simulation.pull(Point::new(0.0, 290.0));
        simulation.let_go();
        assert!(simulation.speeds[0].y > 1.0);
        simulation.step(260);
        assert!(simulation.is_settled);
        assert_apart(&simulation);
    }

    #[test]
    fn a_nudge_brings_everything_back() {
        let places = vec![Point::new(-36.0, 0.0), Point::new(36.0, 0.0), Point::new(0.0, 62.0)];
        let mut simulation = Simulation::new(&snapshot(places.clone(), vec![(0, 1), (1, 2), (2, 0)]), PACE, true);
        simulation.nudge(6.5);
        assert!(!simulation.is_settled);
        simulation.step(260);
        assert!(simulation.is_settled);
        let moved: f64 = places.iter().zip(&simulation.places).map(|(a, b)| (*a - *b).length()).sum();
        assert!(moved / 3.0 < 30.0);
    }

    #[test]
    fn broken_places_are_repaired() {
        let places = vec![Point::new(f64::NAN, f64::INFINITY), Point::new(f64::NEG_INFINITY, f64::NAN)];
        let mut simulation = Simulation::new(&snapshot(places, vec![(0, 1)]), PACE, false);
        simulation.step(30);
        assert!(simulation.places.iter().all(|place| place.is_finite()));
    }
}
