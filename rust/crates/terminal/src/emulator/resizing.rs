use super::Emulator;
use crate::{Cell, Line};
use std::collections::VecDeque;

impl Emulator {
    /// Tells whether anything is different now.
    pub fn resize(&mut self, columns: usize, rows: usize) -> bool {
        let (columns, rows) = (columns.max(2), rows.max(1));
        if (columns, rows) == (self.columns, self.rows) {
            return false;
        }
        if let Some((shell, mut saved)) = self.shell.take() {
            // The program redraws its own screen. Only the shell's output underneath needs to flow again.
            let mut alternate = std::mem::replace(&mut self.screen, shell);
            let (row, column) = (self.row, self.column);
            (self.row, self.column) = (saved.row.min(self.rows - 1), saved.column.min(self.columns - 1));
            self.reflow(columns, rows);
            alternate.iter_mut().for_each(|line| line.cells.truncate(columns));
            alternate.resize(rows, Line::default());
            let shell = std::mem::replace(&mut self.screen, alternate);
            (saved.row, saved.column) = (self.row, self.column);
            self.shell = Some((shell, saved));
            (self.row, self.column) = (row.min(rows - 1), column.min(columns - 1));
        } else {
            self.reflow(columns, rows);
        }
        (self.columns, self.rows) = (columns, rows);
        (self.scroll_top, self.scroll_bottom) = (0, rows - 1);
        self.is_past_edge = false;
        true
    }

    fn reflow(&mut self, columns: usize, rows: usize) {
        let used = self.screen.iter().rposition(|line| line.content_length() > 0).map_or(0, |last| last + 1);
        let used = used.max(self.row + 1);
        let cursor_line = self.scrollback.len() + self.row;
        let mut lines = std::mem::take(&mut self.scrollback);
        lines.extend(self.screen.drain(..used));
        let mut cursor = (cursor_line, self.column);
        if columns != self.columns {
            (lines, cursor) = self.flow(lines, cursor, columns);
        }
        // The cursor stays on the screen even when there is text below it.
        let top = lines.len().saturating_sub(rows).min(cursor.0);
        self.screen = lines.split_off(top).into();
        self.screen.resize(rows, Line::default());
        self.scrollback = lines;
        self.row = cursor.0 - top;
        self.column = cursor.1.min(columns - 1);
        self.trim_scrollback();
    }

    /// Joins the lines that were wrapped, and wraps them again at the new width.
    fn flow(&self, old: VecDeque<Line>, at: (usize, usize), columns: usize) -> (VecDeque<Line>, (usize, usize)) {
        let mut lines = VecDeque::with_capacity(old.len());
        let mut cursor = (0, at.1);
        let mut cells: Vec<Cell> = Vec::new();
        let mut cursor_offset = None;
        let count = old.len();
        for (index, line) in old.into_iter().enumerate() {
            if index == at.0 {
                cursor_offset = Some(cells.len() + at.1);
            }
            let begin = cells.len();
            if line.wraps && index + 1 < count {
                cells.extend(line.cells);
                cells.resize(begin + self.columns, Cell::default());
                continue;
            }
            cells.extend(&line.cells[..line.content_length()]);
            let mut start = 0;
            loop {
                let mut end = cells.len().min(start + columns);
                // Never split a wide character.
                if end < cells.len() && cells[end].width == 0 && end - start > 1 {
                    end -= 1;
                }
                let is_last = end >= cells.len();
                if let Some(offset) = cursor_offset.filter(|&offset| offset >= start && (offset < end || is_last)) {
                    cursor = (lines.len(), (offset - start).min(columns - 1));
                }
                lines.push_back(Line { cells: cells[start..end].to_vec(), wraps: !is_last });
                start = end;
                if is_last {
                    break;
                }
            }
            cells.clear();
            cursor_offset = None;
        }
        (lines, cursor)
    }
}
