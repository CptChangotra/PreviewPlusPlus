//! Finds what is close to a point without looking at everything.

use crate::Point;
use std::collections::HashMap;

#[derive(Clone, Debug)]
pub struct Grid {
    cell: f64,
    cells: HashMap<(i64, i64), Vec<usize>>,
}

impl Grid {
    pub fn new(cell: f64) -> Self {
        Self { cell, cells: HashMap::new() }
    }

    pub fn fill(&mut self, places: &[Point]) {
        self.cells.clear();
        for (index, place) in places.iter().enumerate() {
            self.cells.entry(self.cell_of(*place)).or_default().push(index);
        }
    }

    fn cell_of(&self, place: Point) -> (i64, i64) {
        ((place.x / self.cell).floor() as i64, (place.y / self.cell).floor() as i64)
    }

    /// Everything in the cells up to `reach` away.
    pub fn near(&self, place: Point, reach: f64) -> impl Iterator<Item = usize> + '_ {
        let span = (reach / self.cell).ceil() as i64;
        let (x, y) = self.cell_of(place);
        let cells = (x - span..=x + span).flat_map(move |x| (y - span..=y + span).map(move |y| (x, y)));
        cells.filter_map(|cell| self.cells.get(&cell)).flatten().copied()
    }
}
