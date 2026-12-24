//! What the pointer and the keys do to single dots.

use super::Stage;
use crate::Point;

impl Stage {
    pub fn dot_at(&mut self, point: Point) -> Option<usize> {
        self.frame.dot_at(point)
    }

    /// The pointer is at this point of the canvas, over a dot or not.
    pub fn hover(&mut self, point: Point) {
        self.hovered = self.dot_at(point);
        self.point_at(Some(point));
    }

    /// The pointer is somewhere else, or busy with something else.
    pub fn leave(&mut self) {
        self.motion.is_active |= self.hovered.take().is_some();
        self.point_at(None);
    }

    pub fn point_at(&mut self, point: Option<Point>) {
        let place = point.map(|point| self.motion.camera.to_graph(point, self.size));
        self.motion.is_active |= self.motion.pointer.move_to(place);
    }

    pub fn select(&mut self, index: Option<usize>) {
        self.motion.is_active |= self.selected != index;
        self.selected = index;
    }

    /// Selects the next or the previous dot.
    pub fn step_selection(&mut self, by: isize) {
        let count = self.snapshot.nodes.len();
        if count == 0 {
            return;
        }
        self.leave();
        let next = match self.selected {
            Some(index) => (index + count).saturating_add_signed(by) % count,
            None => 0,
        };
        self.select(Some(next));
    }

    pub fn grab(&mut self, index: usize, point: Point, now: f64) {
        self.motion.camera.stop();
        self.motion.pointer.release(index);
        self.motion.easing = None;
        self.held = Some(index);
        self.selected = Some(index);
        let place = self.motion.camera.to_graph(point, self.size);
        self.motion.put(index, place);
        if self.simulation.is_none() {
            self.keep_places();
            self.simulation = Some(super::Simulation::new(&self.snapshot, super::BOUNCING, true));
        }
        if let Some(simulation) = &mut self.simulation {
            simulation.grab(index, place);
        }
        self.is_settled = false;
        self.last_step = now;
    }

    pub fn pull(&mut self, point: Point) {
        let Some(index) = self.held else { return };
        let place = self.motion.camera.to_graph(point, self.size);
        self.point_at(Some(point));
        self.motion.put(index, place);
        if let Some(simulation) = &mut self.simulation {
            simulation.pull(place);
        }
    }

    pub fn let_go(&mut self) {
        if self.held.take().is_none() {
            return;
        }
        self.has_news = true;
        self.is_settled = false;
        if let Some(simulation) = &mut self.simulation {
            simulation.let_go();
        }
    }
}
