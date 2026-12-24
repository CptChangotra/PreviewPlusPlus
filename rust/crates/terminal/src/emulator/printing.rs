use super::Emulator;
use crate::{Cell, grid::columns};

/// Marks and joiners that may share a cell with a character.
const MAX_CLUSTER: usize = 12;
/// A program could print endless combinations. Past this they show without the extra marks.
const MAX_CLUSTERS: usize = 20_000;

/// The characters of the line-drawing set, and what they look like.
const LINE_DRAWING: (&str, &str) = ("`afgjklmnopqrstuvwxyz{|}~", "◆▒°±┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·");

impl Emulator {
    pub(crate) fn print(&mut self, input: char) {
        let character = if self.draws_lines[self.charset] { drawn(input) } else { input };
        let width = columns(character);
        if width == 0 || self.joins_next {
            self.joins_next = character == '\u{200D}';
            return self.extend_previous(character);
        }
        self.last_character = Some(character);
        if self.is_past_edge && self.modes.wrap {
            self.wrap();
        }
        self.is_past_edge = false;
        if width == 2 && self.column == self.columns - 1 {
            if !self.modes.wrap {
                return;
            }
            self.wrap();
        }
        if self.modes.insert {
            self.insert_blanks(usize::from(width));
        }
        self.clear_wide_partner(self.column);
        if width == 2 {
            self.clear_wide_partner(self.column + 1);
            self.screen[self.row].set(self.column + 1, Cell { width: 0, ..Cell::blank(self.style) });
        }
        self.screen[self.row].set(self.column, Cell::new(character, self.style, width));
        self.column += usize::from(width);
        if self.column >= self.columns {
            self.column = self.columns - 1;
            self.is_past_edge = true;
        }
    }

    fn wrap(&mut self) {
        self.screen[self.row].wraps = true;
        self.column = 0;
        self.line_feed();
    }

    fn extend_previous(&mut self, character: char) {
        let Some(mut column) = (if self.is_past_edge { Some(self.column) } else { self.column.checked_sub(1) }) else {
            return;
        };
        let line = &self.screen[self.row];
        if column > 0 && line.cell(column).width == 0 {
            column -= 1;
        }
        let mut cell = line.cell(column);
        let mut cluster = self.text_of(cell);
        cluster.push(character);
        if cluster.chars().count() > MAX_CLUSTER {
            return;
        }
        cell.code = match self.cluster_codes.get(&cluster) {
            Some(known) => *known,
            None if self.clusters.len() >= MAX_CLUSTERS => return,
            None => {
                let code = Cell::cluster_code(self.clusters.len());
                self.clusters.push(cluster.clone());
                self.cluster_codes.insert(cluster, code);
                code
            }
        };
        self.screen[self.row].set(column, cell);
    }

    /// Overwriting half of a wide character removes the other half too.
    pub(super) fn clear_wide_partner(&mut self, column: usize) {
        let line = &mut self.screen[self.row];
        let cell = line.cell(column);
        if cell.width == 0 && column > 0 {
            line.set(column - 1, Cell::blank(cell.style));
        } else if cell.width == 2 && column + 1 < self.columns {
            line.set(column + 1, Cell::blank(cell.style));
        }
    }

    pub(super) fn repeat_last(&mut self, count: usize) {
        if let Some(character) = self.last_character {
            for _ in 0..count.min(self.columns * self.rows) {
                self.print(character);
            }
        }
    }
}

fn drawn(input: char) -> char {
    let at = LINE_DRAWING.0.chars().position(|known| known == input);
    at.and_then(|at| LINE_DRAWING.1.chars().nth(at)).unwrap_or(input)
}
