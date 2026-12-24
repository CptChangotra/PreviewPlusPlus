use super::Emulator;
use crate::Style;
use std::collections::BTreeSet;

#[derive(Clone, Copy, Debug, Default)]
pub struct SavedCursor {
    pub row: usize,
    pub column: usize,
    style: Style,
    draws_lines: [bool; 2],
    charset: usize,
    origin: bool,
}

/// Wider windows than this have no use for tabs at their end.
pub fn usual_tab_stops() -> BTreeSet<usize> {
    (8..1000).step_by(8).collect()
}

impl Emulator {
    pub(super) fn set_column(&mut self, column: usize) {
        self.column = column.min(self.columns - 1);
        self.is_past_edge = false;
    }

    pub(super) fn move_rows(&mut self, by: isize) {
        // The scroll region stops the cursor only when it starts inside it.
        let top = if self.row >= self.scroll_top { self.scroll_top } else { 0 };
        let bottom = if self.row <= self.scroll_bottom { self.scroll_bottom } else { self.rows - 1 };
        self.row = self.row.saturating_add_signed(by).clamp(top, bottom);
        self.is_past_edge = false;
    }

    pub(super) fn place(&mut self, row: usize, column: usize) {
        self.row =
            if self.modes.origin { (self.scroll_top + row).min(self.scroll_bottom) } else { row.min(self.rows - 1) };
        self.set_column(column);
    }

    pub(super) fn tab(&mut self, count: usize) {
        for _ in 0..count.min(self.columns) {
            let next = self.tab_stops.range(self.column + 1..).next();
            self.set_column(next.copied().unwrap_or(self.columns - 1));
        }
    }

    pub(super) fn tab_back(&mut self, count: usize) {
        for _ in 0..count.min(self.columns) {
            let next = self.tab_stops.range(..self.column).next_back();
            self.set_column(next.copied().unwrap_or(0));
        }
    }

    pub(super) fn save_cursor(&mut self) {
        self.saved = SavedCursor {
            row: self.row,
            column: self.column,
            style: self.style,
            draws_lines: self.draws_lines,
            charset: self.charset,
            origin: self.modes.origin,
        };
    }

    pub(super) fn restore_cursor(&mut self) {
        self.row = self.saved.row.min(self.rows - 1);
        self.set_column(self.saved.column);
        self.style = self.saved.style;
        (self.draws_lines, self.charset) = (self.saved.draws_lines, self.saved.charset);
        self.modes.origin = self.saved.origin;
    }
}
