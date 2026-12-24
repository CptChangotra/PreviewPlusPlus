//! The cursor and the selection.

use super::{Mode, Vim};
use crate::{page::Page, text::Text};
use std::ops::Range;

impl Vim {
    pub(super) fn go(&mut self, page: &mut dyn Page, place: usize) {
        self.wanted_column = None;
        self.go_in_column(page, place);
    }

    /// `j` and `k` still know the column they came from.
    pub(super) fn go_in_column(&mut self, page: &mut dyn Page, place: usize) {
        self.cursor = page.after_signs(place.min(page.text().len()));
        page.select(self.cursor..self.cursor, self.cursor);
    }

    /// Moves by a share of what can be seen.
    pub(super) fn scroll(&mut self, page: &mut dyn Page, direction: f64, share: f64) {
        let lines = (page.lines_on_screen() * share).floor().max(1.0) * direction;
        let text = Text(page.text());
        let Some(line) = text.line_beside(self.cursor, lines as isize) else { return };
        let column = self.wanted_column.unwrap_or_else(|| text.column(self.cursor));
        let target = text.at_column(column, line);
        if self.mode.is_visual() {
            self.cursor = target;
            self.show_selection(page);
        } else {
            self.go_in_column(page, target);
        }
        self.wanted_column = Some(column);
    }

    /// Undo and redo put the cursor somewhere themselves.
    pub(super) fn settle(&mut self, page: &mut dyn Page) {
        self.mode = Mode::Normal;
        let place = Text(page.text()).clamp(page.selection().start);
        self.go(page, place);
    }

    /// From the anchor to the cursor, with the letters at both ends.
    pub(super) fn selected(&self, text: Text) -> Range<usize> {
        let low = text.floor(self.anchor.min(self.cursor).min(text.len()));
        let high = text.floor(self.anchor.max(self.cursor).min(text.len()));
        match self.mode {
            Mode::VisualLine => text.line(low).start..text.line(high).next,
            _ => low..text.after(high),
        }
    }

    pub(super) fn show_selection(&mut self, page: &mut dyn Page) {
        let selected = self.selected(Text(page.text()));
        let end = if self.cursor < self.anchor { selected.start } else { selected.end };
        page.select(selected, end);
    }

    pub(super) fn leave_visual(&mut self, page: &mut dyn Page) {
        self.mode = Mode::Normal;
        let place = Text(page.text()).clamp(self.cursor);
        self.go(page, place);
    }
}
