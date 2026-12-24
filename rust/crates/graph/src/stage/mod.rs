//! The graph as a whole (Swift: WorkspaceGraphController.swift).
//!
//! Time is always given in seconds. Whoever draws the graph calls `advance` before each picture,
//! and may stop as soon as `needs_pictures` says so.

mod camera;
mod mouse;

use crate::{
    Filters, Frame, Point, Snapshot,
    motion::{Leaving, Moment, Motion},
    physics::{Pace, Simulation},
    sizes::radius,
};
use model::link::{Graph, GraphPlaces};
use std::collections::{BTreeSet, HashMap};

/// The physics take 60 steps in a second, however fast the screen is.
const STEP: f64 = 0.0155;
/// Up to so many dots may bounce for longer.
const LIVELY: usize = 300;
/// More than this, and every picture has time for a single step only.
const MANY: usize = 900;

/// For a graph that is already in place and only springs a little.
const BOUNCING: Pace = Pace { glide: 0.89, cooling: 0.022 };
const LIVELY_PACE: Pace = Pace { glide: 0.88, cooling: 0.024 };
const CALM_PACE: Pace = Pace { glide: 0.85, cooling: 0.036 };
const NUDGE: f64 = 5.5;

#[derive(Default)]
pub struct Stage {
    pub snapshot: Snapshot,
    pub neighbors: Vec<BTreeSet<usize>>,
    /// The tenth with the most links. Their names are always there.
    pub hubs: BTreeSet<usize>,
    pub motion: Motion,
    pub frame: Frame,
    pub hovered: Option<usize>,
    pub selected: Option<usize>,
    pub held: Option<usize>,

    radii: Vec<f64>,
    simulation: Option<Simulation>,
    is_settled: bool,
    steps: usize,
    last_step: f64,
    size: (f64, f64),
    query: String,
    /// Whoever has moved the camera does not want it to move by itself.
    has_moved_camera: bool,
    has_been_fitted: bool,
    fits_when_settled: bool,
    /// The dots have come to new places.
    has_news: bool,
}

impl Stage {
    /// Shows other documents or links. `fits` brings all of them into view, unless the reader has moved the camera.
    pub fn build(
        &mut self,
        graph: &Graph,
        filters: &Filters,
        center: Option<&str>,
        saved: &GraphPlaces,
        fits: bool,
        now: f64,
    ) {
        let next = Snapshot::build(graph, filters, center, saved);
        let before = std::mem::replace(&mut self.snapshot, next);
        let known: HashMap<&str, usize> =
            before.nodes.iter().enumerate().map(|(index, node)| (node.id.as_str(), index)).collect();
        let old = std::mem::take(&mut self.motion.shown);
        let nodes = &self.snapshot.nodes;

        self.hovered = None;
        self.held = None;
        self.motion.pointer.move_to(None);
        let selected = self.selected.and_then(|index| before.nodes.get(index));
        self.selected = selected.and_then(|selected| nodes.iter().position(|node| node.id == selected.id));
        self.neighbors = vec![BTreeSet::new(); nodes.len()];
        for &(a, b) in &self.snapshot.edges {
            self.neighbors[a].insert(b);
            self.neighbors[b].insert(a);
        }
        self.radii = nodes.iter().map(|node| radius(node.links)).collect();
        self.hubs = hubs(&self.snapshot);
        self.motion.begin(nodes.iter().map(|node| node.place).collect(), self.snapshot.edges.len());
        self.frame.begin(&self.snapshot, &self.query);
        if !before.nodes.is_empty() {
            let ids: BTreeSet<&str> = nodes.iter().map(|node| node.id.as_str()).collect();
            let gone = before.nodes.iter().zip(&old).filter(|(node, _)| !ids.contains(node.id.as_str()));
            self.motion.leaving = gone
                .map(|(node, place)| Leaving::new(*place, radius(node.links), node.kind, node.is_missing, now))
                .collect();
            let was_at = |node: &crate::Node| known.get(node.id.as_str()).and_then(|index| old.get(*index)).copied();
            self.motion.births = nodes.iter().map(|node| was_at(node).is_none().then_some(now)).collect();
            let from = nodes.iter().map(|node| was_at(node).unwrap_or(node.place)).collect();
            self.motion.easing = Some((from, now));
            self.motion.is_active = true;
        }
        self.start(fits, before.nodes.is_empty(), now);
    }

    fn start(&mut self, fits: bool, is_first: bool, now: f64) {
        let fits = fits || !self.has_been_fitted;
        let count = self.snapshot.nodes.len();
        self.has_been_fitted |= count > 0;
        self.simulation = None;
        self.fits_when_settled = false;
        if fits && !self.has_moved_camera {
            self.fit(None);
        }
        if count > 0 && (is_first || fits) {
            self.motion.open();
        }
        if count < 2 {
            self.is_settled = true;
        } else if self.snapshot.is_settled {
            self.bounce(now);
        } else {
            let is_lively = count <= LIVELY;
            let pace = if is_lively { LIVELY_PACE } else { CALM_PACE };
            self.simulation = Some(Simulation::new(&self.snapshot, pace, false));
            self.is_settled = false;
            self.steps = if is_lively || count > MANY { 1 } else { 2 };
            self.fits_when_settled = fits;
        }
    }

    /// Lets everything spring a little, starting from where it is.
    fn bounce(&mut self, now: f64) {
        let mut simulation = Simulation::new(&self.snapshot, BOUNCING, true);
        simulation.nudge(NUDGE);
        self.motion.easing = None;
        self.motion.follow(&simulation.places);
        self.simulation = Some(simulation);
        self.is_settled = false;
        self.steps = 1;
        self.last_step = now;
    }

    /// The reader has come back to the graph.
    pub fn greet(&mut self, now: f64) {
        if self.snapshot.nodes.is_empty() || self.held.is_some() {
            return;
        }
        self.keep_places();
        self.motion.open();
        if self.snapshot.nodes.len() > 1 {
            self.bounce(now);
        }
    }

    pub fn search(&mut self, query: &str) {
        self.query = query.trim().to_lowercase();
        self.frame.search(&self.snapshot, &self.query);
    }

    pub fn is_searching(&self) -> bool {
        !self.query.is_empty()
    }

    /// The hovered dot, or else the selected one.
    pub fn focused(&self) -> Option<usize> {
        self.hovered.or(self.selected)
    }

    pub fn needs_pictures(&self) -> bool {
        !self.is_settled || self.held.is_some() || self.motion.is_active
    }

    /// Moves everything on to this moment.
    pub fn advance(&mut self, now: f64, size: (f64, f64)) {
        self.size = size;
        self.step(now);
        self.motion.advance(&Moment {
            now,
            size,
            hovered: self.hovered,
            held: self.held,
            focused: self.focused(),
            neighbors: &self.neighbors,
            edges: &self.snapshot.edges,
        });
        self.frame.update(&self.motion, &self.radii, size, now, self.held);
    }

    fn step(&mut self, now: f64) {
        let Some(simulation) = self.simulation.as_mut().filter(|_| now - self.last_step >= STEP) else { return };
        if self.is_settled && self.held.is_none() {
            return;
        }
        self.last_step = now;
        simulation.step(self.steps);
        self.motion.follow(&simulation.places);
        if simulation.is_settled && self.held.is_none() {
            self.is_settled = true;
            self.keep_places();
            self.has_news = true;
            if std::mem::take(&mut self.fits_when_settled) && !self.has_moved_camera {
                self.fit(Some(now));
            }
        }
    }

    fn keep_places(&mut self) {
        for (node, place) in self.snapshot.nodes.iter_mut().zip(&self.motion.targets) {
            node.place = *place;
        }
    }

    /// The places of all dots, if they have changed since the last time.
    pub fn take_places(&mut self) -> Option<GraphPlaces> {
        let place = |(node, place): (&crate::Node, &Point)| (node.id.clone(), (place.x, place.y));
        std::mem::take(&mut self.has_news)
            .then(|| self.snapshot.nodes.iter().zip(&self.motion.targets).map(place).collect())
    }
}

fn hubs(snapshot: &Snapshot) -> BTreeSet<usize> {
    let links = |index: usize| snapshot.nodes[index].links;
    let mut linked: Vec<usize> = (0..snapshot.nodes.len()).filter(|index| links(*index) > 0).collect();
    linked.sort_by_key(|index| std::cmp::Reverse(links(*index)));
    linked.into_iter().take(snapshot.nodes.len().div_ceil(10)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::{document::DocumentKind, link::GraphNode};

    const SIZE: (f64, f64) = (800.0, 600.0);

    fn graph(names: &[&str], edges: &[(usize, usize)]) -> Graph {
        let node =
            |name: &&str| GraphNode { path: format!("{name}.md"), title: (*name).into(), kind: DocumentKind::Markdown };
        Graph { nodes: names.iter().map(node).collect(), edges: edges.to_vec(), missing: Vec::new() }
    }

    /// Runs until nothing moves any more and returns how long that took.
    fn settle(stage: &mut Stage, mut now: f64) -> f64 {
        for _ in 0..2000 {
            now += 1.0 / 60.0;
            stage.advance(now, SIZE);
            if !stage.needs_pictures() {
                return now;
            }
        }
        panic!("It never comes to rest.");
    }

    fn settled() -> (Stage, f64) {
        let mut stage = Stage::default();
        let graph = graph(&["a", "b", "c"], &[(0, 1), (1, 2)]);
        stage.build(&graph, &Filters::default(), None, &GraphPlaces::new(), true, 0.0);
        let now = settle(&mut stage, 0.0);
        (stage, now)
    }

    #[test]
    fn it_opens_comes_to_rest_and_shows_everything() {
        let (mut stage, _) = settled();
        assert!(stage.frame.centers.iter().all(|at| (0.0..=800.0).contains(&at.x) && (0.0..=600.0).contains(&at.y)));
        assert_eq!(stage.hubs, BTreeSet::from([1]));
        let places = stage.take_places().unwrap();
        assert_eq!(places.len(), 3);
        assert_eq!(stage.take_places(), None);
    }

    #[test]
    fn a_new_document_does_not_throw_the_others_around() {
        let (mut stage, now) = settled();
        let places = stage.take_places().unwrap();
        stage.select(Some(1));
        let more = graph(&["a", "new", "b", "c"], &[(0, 2), (2, 3), (1, 3)]);
        stage.build(&more, &Filters::default(), None, &places, false, now);
        assert_eq!(stage.selected, Some(2));
        assert!(stage.motion.leaving.is_empty());
        settle(&mut stage, now);

        let less = graph(&["a", "b"], &[(0, 1)]);
        stage.build(&less, &Filters::default(), None, &places, false, now + 60.0);
        assert_eq!(stage.motion.leaving.len(), 2);
        settle(&mut stage, now + 60.0);
        assert!(stage.motion.leaving.is_empty());
    }

    #[test]
    fn searching_marks_dots_by_name_and_folder() {
        let (mut stage, _) = settled();
        stage.search(" B");
        assert_eq!(stage.frame.matches, [false, true, false]);
        stage.search("");
        assert_eq!(stage.frame.matches, [false; 3]);
    }

    #[test]
    fn a_dot_follows_the_hand() {
        let (mut stage, now) = settled();
        let at = stage.frame.centers[0];
        assert_eq!(stage.dot_at(at), Some(0));
        stage.grab(0, at, now);
        let to = at + Point::new(120.0, 40.0);
        stage.pull(to);
        stage.advance(now + 0.02, SIZE);
        assert!((stage.frame.centers[0] - to).length() < 1e-6);
        stage.let_go();
        assert!(stage.take_places().is_some());
        settle(&mut stage, now);
    }

    #[test]
    fn a_moved_camera_stays() {
        let (mut stage, now) = settled();
        stage.pan(Point::new(50.0, 0.0));
        let camera = stage.motion.camera;
        let graph = graph(&["a", "b", "c", "d"], &[(0, 1), (1, 2)]);
        stage.build(&graph, &Filters::default(), None, &GraphPlaces::new(), true, now);
        settle(&mut stage, now);
        assert_eq!(stage.motion.camera, camera);
        stage.fit(Some(now + 90.0));
        settle(&mut stage, now + 90.0);
        assert_ne!(stage.motion.camera, camera);
    }

    #[test]
    fn arrows_walk_through_all_dots() {
        let (mut stage, _) = settled();
        stage.step_selection(1);
        assert_eq!(stage.selected, Some(0));
        stage.step_selection(-1);
        assert_eq!(stage.selected, Some(2));
        stage.step_selection(1);
        assert_eq!(stage.selected, Some(0));
    }
}
