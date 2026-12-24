use super::Cell;
use std::ops::Range;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Line {
    /// Cells that were never written are left out at the end.
    pub cells: Vec<Cell>,
    /// The text ran past the right edge and goes on in the next line.
    pub wraps: bool,
}

impl Line {
    pub fn cell(&self, column: usize) -> Cell {
        self.cells.get(column).copied().unwrap_or_default()
    }

    pub(crate) fn set(&mut self, column: usize, cell: Cell) {
        self.reach(column + 1);
        self.cells[column] = cell;
    }

    pub(crate) fn fill(&mut self, range: Range<usize>, cell: Cell) {
        if cell == Cell::default() && range.end >= self.cells.len() {
            return self.cells.truncate(range.start);
        }
        self.reach(range.end);
        self.cells[range].fill(cell);
    }

    fn reach(&mut self, length: usize) {
        if self.cells.len() < length {
            self.cells.resize(length, Cell::default());
        }
    }

    /// How many cells hold something worth keeping when the width changes.
    pub(crate) fn content_length(&self) -> usize {
        self.cells.iter().rposition(|cell| *cell != Cell::default()).map_or(0, |last| last + 1)
    }
}
