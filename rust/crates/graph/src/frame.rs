//! The dots of one moment, as they are drawn and as the pointer finds them (Swift: GraphPresentation.swift).

use crate::{Point, Snapshot, grid::Grid, motion::Motion};

/// Beyond this, names end in dots.
const LONGEST_NAME: usize = 22;
/// So many dots do not float.
const TOO_MANY_TO_FLOAT: usize = 1500;

#[derive(Clone, Debug)]
pub struct Frame {
    /// On the canvas.
    pub centers: Vec<Point>,
    pub radii: Vec<f64>,
    pub opacity: Vec<f64>,
    /// The names, short enough to stand beside a dot.
    pub names: Vec<String>,
    /// What the reader searches for.
    pub matches: Vec<bool>,
    grid: Grid,
    /// The grid is only filled when somebody looks something up.
    is_grid_old: bool,
}

impl Default for Frame {
    fn default() -> Self {
        Self {
            centers: Vec::new(),
            radii: Vec::new(),
            opacity: Vec::new(),
            names: Vec::new(),
            matches: Vec::new(),
            grid: Grid::new(64.0),
            is_grid_old: true,
        }
    }
}

impl Frame {
    pub(crate) fn begin(&mut self, snapshot: &Snapshot, query: &str) {
        let count = snapshot.nodes.len();
        self.names = snapshot.nodes.iter().map(|node| shortened(&node.label)).collect();
        self.centers = vec![Point::ZERO; count];
        self.radii = vec![0.0; count];
        self.opacity = vec![1.0; count];
        self.is_grid_old = true;
        self.search(snapshot, query);
    }

    pub(crate) fn search(&mut self, snapshot: &Snapshot, query: &str) {
        let has = |text: &str| text.to_lowercase().contains(query);
        let is_match = |node: &crate::Node| !query.is_empty() && (has(&node.label) || has(&node.path));
        self.matches = snapshot.nodes.iter().map(is_match).collect();
    }

    pub(crate) fn update(&mut self, motion: &Motion, radii: &[f64], size: (f64, f64), now: f64, held: Option<usize>) {
        let zoom = motion.camera.zoom;
        let drift = if radii.len() > TOO_MANY_TO_FLOAT { 0.0 } else { motion.drift() };
        for (index, &radius) in radii.iter().enumerate() {
            let is_held = held == Some(index);
            let (mut place, strength, scale) = match is_held {
                true => (motion.shown[index], 1.0, 1.0),
                false => motion.opened(motion.shown[index], index),
            };
            let afloat = motion.afloat[index];
            if !is_held {
                place += floating(index, now, zoom) * (afloat * drift) + motion.pointer.offsets[index];
            }
            self.centers[index] = motion.camera.to_canvas(place, size);
            let grown = motion.grown(index, now);
            let radius = (radius * scale_of(zoom) * (0.35 + 0.65 * grown) * scale).max(2.2);
            let lift = (1.0 - afloat).max(motion.pointer.nearness[index] * 0.48);
            self.radii[index] = radius + (2.0 + radius * 0.25).min(5.0) * lift;
            self.opacity[index] = grown * strength * motion.brightness[index];
        }
        self.is_grid_old = true;
    }

    /// The dot at a point of the canvas, or one that is very close to it.
    pub(crate) fn dot_at(&mut self, point: Point) -> Option<usize> {
        if std::mem::take(&mut self.is_grid_old) {
            self.grid.fill(&self.centers);
        }
        let distance = |index: usize| (self.centers[index] - point).length();
        let hits = self.grid.near(point, 24.0).filter(|&index| distance(index) <= self.radii[index].max(6.0) + 4.0);
        hits.min_by(|a, b| distance(*a).total_cmp(&distance(*b)))
    }
}

/// Dots grow with the zoom, but less than their distances.
pub fn scale_of(zoom: f64) -> f64 {
    zoom.clamp(0.55, 1.85)
}

fn shortened(name: &str) -> String {
    if name.chars().count() <= LONGEST_NAME {
        return name.to_owned();
    }
    let start: String = name.chars().take(LONGEST_NAME - 1).collect();
    format!("{start}…")
}

/// Every dot sways in its own time.
fn floating(index: usize, now: f64, zoom: f64) -> Point {
    let seed = ((index as u64).wrapping_mul(2_654_435_761) % 10_000) as f64 / 10_000.0;
    let (phase_x, phase_y) = (index as f64 * 1.37, index as f64 * 2.11 + 0.7);
    let x = (now * (0.88 + seed * 0.44) + phase_x).sin() + (now * (1.52 + seed * 0.52) + phase_x * 0.7).cos() * 0.45;
    let y = (now * (0.94 + (1.0 - seed) * 0.42) + phase_y).cos()
        + (now * (1.61 + (1.0 - seed) * 0.48) + phase_y * 0.6).sin() * 0.45;
    Point::new(x, y) * (5.0 / zoom.max(0.35))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_names_are_cut() {
        assert_eq!(shortened("Linear algebra"), "Linear algebra");
        assert_eq!(shortened("Größte gemeinsame Teiler"), "Größte gemeinsame Tei…");
    }
}
