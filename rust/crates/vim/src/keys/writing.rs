//! Insert mode: how it begins and ends, and doing again what was written.

use super::{LastChange, Mode, Vim};
use crate::{page::Page, text::Text};

impl Vim {
    /// Whether the key was one that begins it.
    pub(super) fn writing_key(&mut self, page: &mut dyn Page, key: char) -> bool {
        let text = Text(page.text());
        let line = text.line(self.cursor);
        let place = match key {
            'i' => self.cursor,
            'a' if self.cursor < line.end => text.after(self.cursor),
            'a' => self.cursor,
            'I' => page.after_signs(text.skip_spaces(line.start, line.end)),
            'A' => line.end,
            'o' | 'O' if !page.is_writable() => {
                page.refuse();
                return true;
            }
            'o' => {
                page.select(line.end..line.end, line.end);
                self.has_changed = true;
                // The editor knows how lists go on.
                page.new_line();
                page.selection().start
            }
            'O' => {
                let space = text.0[line.start..line.end].trim_start_matches([' ', '\t']).len();
                let indent = text.0[line.start..line.end - space].to_owned();
                self.replace(page, line.start..line.start, &format!("{indent}\n"));
                line.start + indent.len()
            }
            _ => return false,
        };
        self.write_at(page, place);
        true
    }

    pub(super) fn write_at(&mut self, page: &mut dyn Page, place: usize) {
        if !page.is_writable() {
            return page.refuse();
        }
        self.mode = Mode::Insert;
        self.wanted_column = None;
        self.insert_start = place.min(page.text().len());
        page.select(self.insert_start..self.insert_start, self.insert_start);
    }

    pub(super) fn finish_writing(&mut self, page: &mut dyn Page) {
        let end = page.selection().start;
        let text = Text(page.text());
        if !self.is_repeating {
            let written = if end > self.insert_start {
                let last = page.end_of_typed(self.insert_start, end).clamp(end, text.len());
                text.0.get(self.insert_start..last).unwrap_or_default().to_owned()
            } else {
                String::new()
            };
            if self.has_changed || !written.is_empty() {
                self.last_change = Some(LastChange { keys: self.keys.clone(), written: Some(written) });
            }
        }
        self.mode = Mode::Normal;
        let place = text.clamp(if end > text.line(end).start { text.before(end) } else { end });
        self.go(page, place);
    }

    /// `.`
    pub(super) fn repeat_change(&mut self, page: &mut dyn Page) {
        let Some(change) = self.last_change.clone().filter(|_| !self.is_repeating) else { return };
        self.is_repeating = true;
        self.pending.clear();
        for key in change.keys {
            self.press(page, key);
        }
        if self.mode == Mode::Insert {
            if let Some(written) = change.written.filter(|written| !written.is_empty()) {
                let place = page.selection();
                let end = place.start + written.len();
                page.replace(place, &written, end);
            }
            self.finish_writing(page);
        }
        self.is_repeating = false;
        self.has_changed = false;
    }
}
