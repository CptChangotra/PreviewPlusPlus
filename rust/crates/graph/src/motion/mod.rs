//! What moves for the eyes only (Swift: GraphAnimatorState). None of it reaches the physics or the saved places.

mod bloom;
mod camera;
mod pointer;

pub use camera::Camera;

use crate::Point;
use bloom::Bloom;
use model::document::DocumentKind;
use pointer::PointerField;
use std::collections::BTreeSet;

/// How long a dot takes to appear, to go, or to its new place, in seconds.
pub const CHANGE: f64 = 0.25;
/// How long the sparks run along the links of the dot under the pointer.
const PULSE: f64 = 0.48;
/// Up to so many dots, all names are always there.
pub const FEW: usize = 150;
/// How bright the dots are that have nothing to do with the one under the pointer.
const DIMMED: f64 = 0.15;

/// A dot that is not in the graph any more.
#[derive(Clone, Debug, PartialEq)]
pub struct Leaving {
    pub place: Point,
    pub radius: f64,
    pub kind: DocumentKind,
    pub is_missing: bool,
    start: f64,
    /// From 1 to 0.
    pub strength: f64,
}

impl Leaving {
    pub fn new(place: Point, radius: f64, kind: DocumentKind, is_missing: bool, now: f64) -> Self {
        Self { place, radius, kind, is_missing, start: now, strength: 1.0 }
    }
}

/// What the picture is about at this moment.
pub struct Moment<'a> {
    pub now: f64,
    pub size: (f64, f64),
    pub hovered: Option<usize>,
    pub held: Option<usize>,
    /// The hovered or else the selected dot, whose neighbours stay bright.
    pub focused: Option<usize>,
    pub neighbors: &'a [BTreeSet<usize>],
    pub edges: &'a [(usize, usize)],
}

#[derive(Clone, Debug, Default)]
pub struct Motion {
    pub camera: Camera,
    /// Where the physics have the dots, and where they are drawn on their way there.
    pub targets: Vec<Point>,
    pub shown: Vec<Point>,
    pub(super) easing: Option<(Vec<Point>, f64)>,
    /// When each dot appeared, if that was only just now.
    pub(super) births: Vec<Option<f64>>,
    pub leaving: Vec<Leaving>,

    pub brightness: Vec<f64>,
    /// 1 floats freely, 0 rests under the pointer.
    pub afloat: Vec<f64>,
    /// How much each link stands out.
    pub lit: Vec<f64>,
    /// The names of dots fade when one zooms out of a large graph.
    pub names: f64,

    pub pointer: PointerField,
    bloom: Option<Bloom>,
    last_hovered: Option<usize>,
    pulse_start: Option<f64>,
    /// How far the sparks have come, from 0 to 1.
    pub pulse: Option<f64>,

    last: Option<f64>,
    pub is_active: bool,
}

impl Motion {
    /// Gets ready for another set of dots, which are not new to the eyes.
    pub fn begin(&mut self, places: Vec<Point>, edges: usize) {
        let count = places.len();
        self.shown.clone_from(&places);
        self.targets = places;
        self.easing = None;
        self.births = vec![None; count];
        self.leaving.clear();
        self.brightness = vec![1.0; count];
        self.afloat = vec![1.0; count];
        self.lit = vec![0.0; edges];
        self.pointer.reset(count);
        self.last_hovered = None;
        self.pulse_start = None;
    }

    /// Everything springs out of the middle.
    pub fn open(&mut self) {
        self.bloom = Some(Bloom::around(Point::middle_of(&self.shown)));
        self.is_active = true;
    }

    /// The physics have new places.
    pub fn follow(&mut self, places: &[Point]) {
        self.targets.clear();
        self.targets.extend_from_slice(places);
        if self.easing.is_none() {
            self.shown.clone_from(&self.targets);
        }
    }

    pub fn put(&mut self, index: usize, place: Point) {
        self.targets[index] = place;
        self.shown[index] = place;
    }

    pub fn advance(&mut self, moment: &Moment<'_>) {
        let now = moment.now;
        let passed = self.last.map_or(1.0 / 60.0, |last| (now - last).clamp(0.001, 0.05));
        self.last = Some(now);
        let mut is_active = self.camera.advance(now, passed, moment.size);
        is_active |= self.ease(now);
        is_active |= self.births.iter().flatten().any(|birth| now - birth < CHANGE);
        for leaving in &mut self.leaving {
            leaving.strength = 1.0 - ((now - leaving.start) / CHANGE).clamp(0.0, 1.0);
        }
        self.leaving.retain(|leaving| leaving.strength > 0.0);
        is_active |= !self.leaving.is_empty();
        is_active |= self.fade(moment, 1.0 - (-passed * 16.0).exp());
        is_active |= self.pointer.advance(passed, self.camera.zoom, &self.shown, moment.hovered, moment.held);
        is_active |= self.send_sparks(moment);
        if let Some(bloom) = &mut self.bloom {
            if bloom.advance(now) { is_active = true } else { self.bloom = None }
        }
        self.is_active = is_active;
    }

    /// Moves the dots on to the places they have after a change of the documents.
    fn ease(&mut self, now: f64) -> bool {
        let share = |start: f64| 1.0 - (1.0 - ((now - start) / CHANGE).clamp(0.0, 1.0)).powi(3);
        match &self.easing {
            Some((from, start)) if share(*start) < 1.0 && from.len() == self.targets.len() => {
                let share = share(*start);
                self.shown = from.iter().zip(&self.targets).map(|(from, to)| from.towards(*to, share)).collect();
                true
            }
            _ => {
                self.easing = None;
                self.shown.clone_from(&self.targets);
                false
            }
        }
    }

    /// Dims what is not near the focused dot, and lights its links.
    fn fade(&mut self, moment: &Moment<'_>, step: f64) -> bool {
        let mut is_active = false;
        let mut go = |value: &mut f64, target: f64| {
            if (target - *value).abs() <= 0.004 {
                *value = target;
            } else {
                *value += (target - *value) * step;
                is_active = true;
            }
        };
        for (index, brightness) in self.brightness.iter_mut().enumerate() {
            let is_near = moment.focused.is_none_or(|focus| focus == index || moment.neighbors[focus].contains(&index));
            go(brightness, if is_near { 1.0 } else { DIMMED });
        }
        for (index, afloat) in self.afloat.iter_mut().enumerate() {
            let rests = moment.hovered == Some(index) || moment.held == Some(index);
            go(afloat, if rests { 0.0 } else { 1.0 });
        }
        for (lit, (a, b)) in self.lit.iter_mut().zip(moment.edges) {
            let is_lit = moment.focused.is_some_and(|focus| focus == *a || focus == *b);
            go(lit, if is_lit { 1.0 } else { 0.0 });
        }
        let has_names = self.shown.len() <= FEW || self.camera.zoom >= 0.25;
        go(&mut self.names, if has_names { 1.0 } else { 0.0 });
        is_active
    }

    /// Sparks run once from the hovered dot to its neighbours, which makes the links easy to follow.
    fn send_sparks(&mut self, moment: &Moment<'_>) -> bool {
        if moment.hovered != self.last_hovered {
            self.last_hovered = moment.hovered;
            self.pulse_start = moment.hovered.map(|_| moment.now);
        }
        if moment.held.is_some() {
            self.pulse_start = None;
        }
        self.pulse = self.pulse_start.map(|start| ((moment.now - start) / PULSE).max(0.0)).filter(|pulse| *pulse < 1.0);
        if self.pulse.is_none() {
            self.pulse_start = None;
        }
        self.pulse.is_some()
    }

    /// How a dot is drawn during the opening: where, how strongly and how large.
    pub fn opened(&self, place: Point, index: usize) -> (Point, f64, f64) {
        self.bloom.as_ref().map_or((place, 1.0, 1.0), |bloom| bloom.at(place, index))
    }

    /// How far everything drifts. It comes to rest, so that a quiet graph costs nothing.
    pub fn drift(&self) -> f64 {
        self.bloom.as_ref().map_or(0.0, Bloom::drift)
    }

    /// From 0 to 1 while a dot appears.
    pub fn grown(&self, index: usize, now: f64) -> f64 {
        self.births
            .get(index)
            .copied()
            .flatten()
            .map_or(1.0, |birth| 1.0 - (1.0 - ((now - birth) / CHANGE).clamp(0.0, 1.0)).powi(3))
    }
}
