use super::{Emulator, SCROLLBACK};
use crate::{Cell, Color, Line, Style};
use std::ops::Range;

impl Emulator {
    /// Erased space takes the current background, as programs that paint their whole screen expect.
    fn blank(&self) -> Cell {
        Cell::blank(Style { background: self.style.background, ..Style::default() })
    }

    fn blank_line(&self) -> Line {
        let mut line = Line::default();
        if self.style.background != Color::Standard {
            line.fill(0..self.columns, self.blank());
        }
        line
    }

    pub(super) fn line_feed(&mut self) {
        if self.row == self.scroll_bottom {
            self.scroll_up(1, self.scroll_top, true);
        } else if self.row < self.rows - 1 {
            self.row += 1;
        }
    }

    pub(super) fn reverse_line_feed(&mut self) {
        if self.row == self.scroll_top {
            self.scroll_down(1, self.scroll_top);
        } else {
            self.row = self.row.saturating_sub(1);
        }
        self.is_past_edge = false;
    }

    /// Moves the lines from `top` to the end of the scroll region up. `keeping` puts what leaves the
    /// screen into the scrollback.
    pub(super) fn scroll_up(&mut self, count: usize, top: usize, keeping: bool) {
        let count = count.min(self.scroll_bottom + 1 - top);
        let blank = self.blank_line();
        let gone = self.screen.drain(top..top + count);
        if keeping && top == 0 && self.shell.is_none() {
            self.scrollback.extend(gone);
            self.trim_scrollback();
        } else {
            drop(gone);
        }
        let end = self.scroll_bottom + 1 - count;
        self.screen.splice(end..end, std::iter::repeat_n(blank, count));
    }

    pub(super) fn trim_scrollback(&mut self) {
        let extra = self.scrollback.len().saturating_sub(SCROLLBACK);
        self.scrollback.drain(..extra);
        self.dropped += extra;
    }

    pub(super) fn scroll_down(&mut self, count: usize, top: usize) {
        let count = count.min(self.scroll_bottom + 1 - top);
        let blank = self.blank_line();
        self.screen.drain(self.scroll_bottom + 1 - count..=self.scroll_bottom);
        self.screen.splice(top..top, std::iter::repeat_n(blank, count));
    }

    pub(super) fn erase(&mut self, range: Range<usize>) {
        if range.is_empty() {
            return;
        }
        self.clear_wide_partner(range.start);
        self.clear_wide_partner(range.end - 1);
        let blank = self.blank();
        let line = &mut self.screen[self.row];
        if range.end == self.columns {
            line.wraps = false;
        }
        line.fill(range, blank);
        self.is_past_edge = false;
    }

    /// 0 clears to the end, 1 to the beginning, 2 everything.
    pub(super) fn erase_line(&mut self, mode: usize) {
        match mode {
            0 => self.erase(self.column..self.columns),
            1 => self.erase(0..self.column + 1),
            2 => self.erase(0..self.columns),
            _ => {}
        }
    }

    /// The same for the screen, and 3 for what is above it.
    pub(super) fn erase_display(&mut self, mode: usize) {
        let blank = self.blank_line();
        match mode {
            0 => {
                self.erase_line(0);
                self.screen[self.row + 1..].fill(blank);
            }
            1 => {
                self.erase_line(1);
                self.screen[..self.row].fill(blank);
            }
            2 => self.screen.fill(blank),
            3 => self.forget_scrollback(),
            _ => {}
        }
    }

    fn forget_scrollback(&mut self) {
        self.dropped += self.scrollback.len();
        self.scrollback.clear();
    }

    pub(super) fn insert_blanks(&mut self, count: usize) {
        let blank = self.blank();
        let cells = &mut self.screen[self.row].cells;
        if self.column < cells.len() {
            let count = count.min(self.columns - self.column);
            cells.splice(self.column..self.column, std::iter::repeat_n(blank, count));
            cells.truncate(self.columns);
            self.is_past_edge = false;
        }
    }

    pub(super) fn delete_characters(&mut self, count: usize) {
        self.is_past_edge = false;
        let blank = self.blank();
        let line = &mut self.screen[self.row];
        let length = line.cells.len();
        if self.column < length {
            let count = count.min(self.columns - self.column);
            line.cells.drain(self.column..length.min(self.column + count));
            if self.style.background != Color::Standard {
                line.fill(self.columns - count..self.columns, blank);
            }
        }
    }

    /// Clears the screen and its history but keeps the line being typed.
    pub fn clear(&mut self) {
        if self.shell.is_some() {
            return;
        }
        let line = std::mem::take(&mut self.screen[self.row]);
        self.forget_scrollback();
        self.dropped += self.row;
        self.screen.fill(Line::default());
        self.screen[0] = line;
        self.row = 0;
    }
}
